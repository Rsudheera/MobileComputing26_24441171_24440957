"""MSG-03.2: independent dispatch and outcome contention.

Only disposable GitHub Actions Postgres clone; no hosted writes, real tokens,
network calls or new Python dependencies. Never log token-bearing responses.
"""
import json
import os
import re
import subprocess
import time
import uuid
from pathlib import Path

CONTAINER = os.environ.get("PG_CONTAINER", "")
DB = "msg03_ci"
ROOT = Path(__file__).resolve().parents[3]
OWNER = "00000000-0000-0000-0000-000000000001"
OWNER_SESSION = "00000000-0000-0000-0000-000000000002"
PROCESSES = []


def check(condition, message):
    if not condition:
        raise AssertionError(message)


def command(db=DB, name="msg03_monitor"):
    return [
        "docker", "exec", "-i", "-e", "PGAPPNAME=" + name, CONTAINER,
        "psql", "-X", "-qAt", "-v", "ON_ERROR_STOP=1",
        "-v", "VERBOSITY=verbose", "-U", "postgres", "-d", db,
    ]


def query(sql, db=DB):
    result = subprocess.run(
        command(db), input=sql + "\n", text=True, capture_output=True,
        timeout=20, check=True,
    )
    return result.stdout.strip()


def sqlstr(value):
    return "'" + str(value).replace("'", "''") + "'"


def uid(value):
    return sqlstr(str(uuid.UUID(str(value)))) + "::uuid"


def start(name, rpc):
    # Trusted database role, isolated CI clone, never exposed to clients.
    sql = (
        "begin isolation level read committed;\n"
        "set local statement_timeout='30s';\n"
        "set local lock_timeout='20s';\n"
        "set local idle_in_transaction_session_timeout='60s';\n"
        f"select {rpc}::text;\n"
        "select 'MSG03_READY';\n"
    )
    process = subprocess.Popen(command(name=name), stdin=subprocess.PIPE,
                               stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
    PROCESSES.append(process)
    process.stdin.write(sql)
    process.stdin.flush()
    return process


def release(process, action="commit"):
    check(action in ("commit", "rollback"), "Invalid transaction action")
    process.stdin.write(action + ";\n\\q\n")
    process.stdin.flush()


def finish(process, expected_error=None):
    out, err = process.communicate(timeout=35)
    if expected_error is not None:
        state, detail = expected_error
        check(process.returncode != 0 and state in err and detail in err,
              f"Expected {state}/{detail}; rc={process.returncode}")
        return None
    check(process.returncode == 0, "Notification worker session failed")
    rows = [json.loads(line) for line in out.splitlines() if line.startswith("{")]
    check(len(rows) == 1, "Expected one RPC result")
    return rows[0]


def wait_for(sql, processes, description):
    deadline = time.monotonic() + 12
    while time.monotonic() < deadline:
        for process in processes:
            if process.poll() is not None:
                out, err = process.communicate(timeout=2)
                raise AssertionError(
                    f"Session exited before {description}"
                )
        if query(sql) == "t":
            return
        time.sleep(0.08)
    raise AssertionError(f"Timed out waiting for {description}")


def ready(name, process):
    wait_for(
        "select exists(select 1 from pg_stat_activity where datname='msg03_ci' "
        f"and application_name={sqlstr(name)} and state='idle in transaction' "
        "and query like '%MSG03_READY%');", [process], "first RPC to hold locks",
    )


def blocked(first_name, second_name, first, second):
    wait_for(
        "select exists(select 1 from pg_stat_activity w "
        "join pg_stat_activity h on h.pid=any(pg_blocking_pids(w.pid)) "
        f"where w.datname='msg03_ci' and w.application_name={sqlstr(second_name)} "
        f"and h.application_name={sqlstr(first_name)});",
        [first, second], "second session blocked by first",
    )


def key():
    return str(uuid.uuid4())


def main():
    check(os.environ.get("GITHUB_ACTIONS") == "true"
          and re.fullmatch(r"[0-9a-f]{12,64}", CONTAINER) is not None,
          "CI service container required")
    check(query("select count(*) from app_private.notification_dispatch_attempts;", "cls02_ci") == "0",
          "Baseline not empty")
    query("create database msg03_ci template cls02_ci;", "postgres")
    try:
        fixture = (ROOT / "supabase/tests/msg-02-notification-event-storage.sql").read_text(encoding="utf-8")
        guard = "if current_database()<>'cls02_ci' then"
        check(fixture.count(guard) == 1 and fixture.rstrip().endswith("rollback;"), "Fixture guard changed")
        # Commit only in the disposable clone, not in original regression or hosted DB.
        fixture = fixture.replace(guard, "if current_database()<>'msg03_ci' then", 1)
        query(fixture.rstrip()[:-len("rollback;")] + "commit;")
        d = json.loads(query("""
          select jsonb_build_object(
            'ia',(select institute_id from app_private.notification_events where event_type='ATTENDANCE_PRESENT' limit 1),
            'ib',(select i.id from public.institutes i where not exists(select 1 from app_private.notification_events e where e.institute_id=i.id) limit 1),
            'present',(select d.id from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.event_type='ATTENDANCE_PRESENT' and d.initial_status='QUEUED'),
            'absent',(select d.id from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.event_type='ATTENDANCE_ABSENT' and d.initial_status='QUEUED'));
        """))
        def reserve(target, req=None, tenant="ia"):
            return f"app_private.reserve_notification_delivery({uid(d[tenant])},{uid(req or key())},{uid(d[target])})"

        def begin(reservation):
            return f"app_private.begin_notification_dispatch({uid(d['ia'])},{uid(reservation)})"

        def outcome(attempt, value):
            return f"app_private.record_notification_simulation_outcome({uid(d['ia'])},{uid(attempt)},{sqlstr(value)})"

        def rpc(sql):
            return json.loads(query("select " + sql + "::text;"))

        def expect(x, status):
            check(x.get("status") == status, f"Expected {status}, got {x.get('status')}")
            return x

        # Real competing reservation transactions and rollback of the first.
        a = start("msg_reserve_rollback", reserve("present"))
        ready("msg_reserve_rollback", a)
        b = start("msg_reserve_wait", reserve("present"))
        blocked("msg_reserve_rollback", "msg_reserve_wait", a, b)
        expect(rpc(reserve("present", tenant="ib")), "NO_WORK")
        release(a, "rollback")
        rolled = expect(finish(a), "RESERVED")
        ready("msg_reserve_wait", b)
        release(b)
        saved = expect(finish(b), "RESERVED")
        rid = saved["reservation_id"]
        check(rid != rolled["reservation_id"], "Rolled-back reservation reused")
        print("PASS: reservation rollback and independent tenant", flush=True)

        # Concurrent start for the same reservation; only committed winner
        # receives new simulation authorization, replay cannot submit again.
        a = start("msg_dispatch_first", begin(rid))
        ready("msg_dispatch_first", a)
        b = start("msg_dispatch_wait", begin(rid))
        blocked("msg_dispatch_first", "msg_dispatch_wait", a, b)
        release(a)
        started = expect(finish(a), "STARTED")
        release(b)
        replay = expect(finish(b), "EXISTING")
        aid = started["attempt_id"]
        check(started["may_simulate"] is True and replay["attempt_id"] == aid
              and replay["may_simulate"] is False and started["external_delivery_allowed"] is False,
              "Duplicate dispatch permission")
        expect(rpc(reserve("present")), "NO_WORK")
        print("PASS: exactly one committed dispatch fence", flush=True)

        # Concurrent identical completion, then prove acceptance fences retry.
        a = start("msg_outcome_first", outcome(aid, "ACCEPTED"))
        ready("msg_outcome_first", a)
        b = start("msg_outcome_wait", outcome(aid, "ACCEPTED"))
        blocked("msg_outcome_first", "msg_outcome_wait", a, b)
        release(a)
        first = expect(finish(a), "RECORDED")
        release(b)
        retry = expect(finish(b), "RECORDED")
        check(first["created"] is True and retry == dict(first, created=False)
              and first["provider_reference"].startswith("SIM-"), "Outcome replay mismatch")
        expect(rpc(reserve("present")), "NO_WORK")
        check(query(f"select delivery_status from app_private.notification_delivery_state where delivery_id={uid(d['present'])};") == "SENT",
              "Simulated acceptance not projected")
        print("PASS: outcome replay and accepted-attempt fence", flush=True)

        # Revalidate after reservation, before dispatch. Roll back the synthetic
        # preference change so the same fixture can exercise permanent rejection.
        q = expect(rpc(reserve("absent")), "RESERVED")
        rid2 = q["reservation_id"]
        blocked_result = json.loads(query(
            "begin; update public.institutes set notification_preferences="
            "jsonb_set(notification_preferences,'{sms_v1,attendance_absent_enabled}','false') "
            f"where id={uid(d['ia'])}; select {begin(rid2)}::text; rollback;"))
        check(blocked_result["status"] == "BLOCKED" and blocked_result["failure_code"] == "PREFERENCE_CHANGED",
              "Dispatch did not revalidate preference")
        a2 = expect(rpc(begin(rid2)), "STARTED")
        o2 = expect(rpc(outcome(a2["attempt_id"], "REJECTED_FINAL")), "RECORDED")
        check(o2["retry_at"] is None and o2["failure_code"] == "PROVIDER_REJECTED_PERMANENT",
              "Permanent rejection incorrectly retryable")
        expect(rpc(reserve("absent")), "NO_WORK")
        check(query("select count(*) from app_private.notification_dispatch_attempts;") == "2"
              and query("select count(*) from app_private.notification_dispatch_outcomes;") == "2"
              and query("select count(*) from app_private.notification_events;") == "9"
              and query("select count(*) from app_private.notification_delivery_state where delivery_status='DELIVERED';") == "0",
              "Dispatch reconciliation mismatch")
        print("PASS: pre-dispatch revalidation, permanent rejection, no real delivery", flush=True)
    finally:
        for process in PROCESSES:
            if process.poll() is None:
                process.kill()
                process.communicate(timeout=5)
        query("drop database msg03_ci with (force);", "postgres")
    for table in ("app_private.notification_dispatch_attempts", "app_private.notification_dispatch_outcomes",
                  "app_private.notification_queue_events", "app_private.notification_events"):
        check(query("select count(*) from " + table + ";", "cls02_ci") == "0", "Baseline changed")


if __name__ == "__main__":
    main()
