"""MSG-03.4/03.5: independent simulator and signed callback contention.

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
DB = "msgcallback_ci"
ROOT = Path(__file__).resolve().parents[3]
OWNER = "00000000-0000-0000-0000-000000000001"
OWNER_SESSION = "00000000-0000-0000-0000-000000000002"
PROCESSES = []


def check(condition, message):
    if not condition:
        raise AssertionError(message)


def command(db=DB, name="msgcallback_monitor"):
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
        "select 'MSGCALLBACK_READY';\n"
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
        "select exists(select 1 from pg_stat_activity where datname='msgcallback_ci' "
        f"and application_name={sqlstr(name)} and state='idle in transaction' "
        "and query like '%MSGCALLBACK_READY%');", [process], "first RPC to hold locks",
    )


def blocked(first_name, second_name, first, second):
    wait_for(
        "select exists(select 1 from pg_stat_activity w "
        "join pg_stat_activity h on h.pid=any(pg_blocking_pids(w.pid)) "
        f"where w.datname='msgcallback_ci' and w.application_name={sqlstr(second_name)} "
        f"and h.application_name={sqlstr(first_name)});",
        [first, second], "second session blocked by first",
    )


def key():
    return str(uuid.uuid4())


def main():
    check(os.environ.get("GITHUB_ACTIONS") == "true"
          and re.fullmatch(r"[0-9a-f]{12,64}", CONTAINER) is not None,
          "CI service container required")
    check(query("select count(*) from app_private.notification_simulator_callbacks;", "cls02_ci") == "0",
          "Baseline not empty")
    query("create database msgcallback_ci template cls02_ci;", "postgres")
    try:
        fixture = (ROOT / "supabase/tests/msg-02-notification-event-storage.sql").read_text(encoding="utf-8")
        guard = "if current_database()<>'cls02_ci' then"
        check(fixture.count(guard) == 1 and fixture.rstrip().endswith("rollback;"), "Fixture guard changed")
        fixture = fixture.replace(guard, "if current_database()<>'msgcallback_ci' then", 1)
        query(fixture.rstrip()[:-len("rollback;")] + "commit;")
        d = json.loads(query("""
          select jsonb_build_object(
            'ia',(select institute_id from app_private.notification_events where event_type='ATTENDANCE_PRESENT' limit 1),
            'present',(select d.id from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.event_type='ATTENDANCE_PRESENT' and d.initial_status='QUEUED'),
            'absent',(select d.id from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.event_type='ATTENDANCE_ABSENT' and d.initial_status='QUEUED'));
        """))
        def rpc(sql):
            return json.loads(query("select " + sql + "::text;"))

        def reserve(target):
            return rpc(f"app_private.reserve_notification_delivery({uid(d['ia'])},{uid(key())},{uid(d[target])})")

        def simulate(rid):
            return f"app_private.simulate_notification_dispatch({uid(d['ia'])},{uid(rid)},'ACCEPTED')"

        def envelope(aid, status):
            return rpc(f"app_private.build_simulated_notification_callback({uid(d['ia'])},{uid(aid)},{uid(key())},{sqlstr(status)})")

        def callback(p):
            return ("app_private.process_simulated_notification_callback("
                    f"{uid(p['institute_id'])},{uid(p['attempt_id'])},"
                    f"{sqlstr(p['provider_reference'])},{uid(p['callback_event_id'])},"
                    f"{sqlstr(p['reported_status'])},{int(p['event_epoch'])},{sqlstr(p['signature'])})")

        def race(first_name, second_name, first_rpc, second_rpc, first_action="commit"):
            first = start(first_name, first_rpc)
            ready(first_name, first)
            second = start(second_name, second_rpc)
            blocked(first_name, second_name, first, second)
            release(first, first_action)
            result_first = finish(first)
            ready(second_name, second)
            release(second)
            return result_first, finish(second)

        q = reserve("present")
        check(q["status"] == "RESERVED", "Reservation failed")
        sim = simulate(q["reservation_id"])
        a, b = race("sim_first", "sim_wait", sim, sim)
        check(a["status"] == "SIMULATED" and a["created"] is True
              and b == dict(a, status="EXISTING", created=False), "Concurrent simulation duplicated")
        aid = a["attempt_id"]
        cb = callback(envelope(aid, "DELIVERED"))
        a, b = race("cb_first", "cb_wait", cb, cb)
        check(a["disposition"] == "APPLIED" and a["created"] is True
              and b == dict(a, status="EXISTING", created=False), "Concurrent exact callback duplicated")
        print("PASS: one simulation attempt and one exact signed callback", flush=True)

        q = reserve("absent")
        check(q["status"] == "RESERVED", "Second reservation failed")
        a = rpc(simulate(q["reservation_id"]))
        aid = a["attempt_id"]
        first_cb = callback(envelope(aid, "FAILED"))
        second_cb = callback(envelope(aid, "DELIVERED"))
        a, b = race("cb_rollback", "cb_commit", first_cb, second_cb, "rollback")
        check(a["disposition"] == "APPLIED" and b["disposition"] == "APPLIED"
              and a["callback_id"] != b["callback_id"], "Rolled-back terminal callback fenced committed callback")
        c = rpc(first_cb)
        check(c["disposition"] == "IGNORED_TERMINAL", "Late conflict regressed committed terminal")
        check(query("select count(*) from app_private.notification_simulator_runs;") == "2"
              and query("select count(*) from app_private.notification_dispatch_attempts;") == "2"
              and query("select count(*) from app_private.notification_simulator_callbacks;") == "3"
              and query("select count(*) from app_private.notification_simulator_callbacks where disposition='APPLIED';") == "2"
              and query("select count(*) from app_private.notification_delivery_state where delivery_status='DELIVERED';") == "2",
              "Final simulation/callback evidence mismatch")
        print("PASS: terminal rollback, conflict handling and two simulated deliveries", flush=True)
        # Worker acquires the same tenant lock without waiting; another tenant
        # remains independently processable. Rollback permits the same candidate
        # to be picked again, without leaving a phantom attempt or reservation.
        worker = f"app_private.run_notification_simulation_step({uid(d['ia'])},'ACCEPTED')"
        other = query("select id from public.institutes where id<>" + uid(d['ia']) + " and status='ACTIVE' order by id limit 1;")
        check(bool(other), "Second active institute missing")
        n = int(query("select count(*) from app_private.notification_queue_events;"))
        first = start("worker_first", worker)
        ready("worker_first", first)
        busy = rpc(worker)
        check(busy["status"] == "BUSY" and busy["processed"] is False, "Concurrent worker did not skip locked tenant")
        foreign = rpc(f"app_private.run_notification_simulation_step({uid(other)},'ACCEPTED')")
        check(foreign["status"] == "NO_WORK", "Independent empty tenant did not remain available")
        release(first, "rollback")
        rolled = finish(first)
        check(rolled["status"] in ("BLOCKED", "SIMULATED")
              and int(query("select count(*) from app_private.notification_queue_events;")) == n, "Worker rollback leaked evidence")
        committed = rpc(worker)
        check(committed["status"] == rolled["status"] and committed["delivery_id"] == rolled["delivery_id"]
              and int(query("select count(*) from app_private.notification_queue_events;")) == n + 1,
              "Worker rollback prevented safe recovery or duplicated reservation")
        print("PASS: worker skips busy tenant, independent tenant proceeds, rollback recovery", flush=True)
        # Two due institutes, same lock ordering as the worker and config.
        # A concurrent tick skips the held tenant and handles the other one.
        config = "app_private.configure_notification_simulation_schedule"
        rpc(f"{config}({uid(d['ia'])},true,60)")
        rpc(f"{config}({uid(other)},true,60)")
        tick = "app_private.run_notification_simulation_scheduler_tick()"
        first = start("scheduler_first", tick)
        ready("scheduler_first", first)
        second = rpc(tick)
        check(second["status"] == "NO_WORK" and second["institute_id"] == other
              and second["run_count"] == 1, "Scheduler did not skip the busy tenant")
        release(first, "rollback")
        rolled = finish(first)
        check(rolled["institute_id"] == d["ia"] and rolled["run_count"] == 1,
              "First scheduled institute mismatch")
        recovered = rpc(tick)
        check(recovered["institute_id"] == d["ia"] and recovered["status"] == rolled["status"]
              and recovered["delivery_id"] == rolled["delivery_id"] and recovered["run_count"] == 1,
              "Rolled-back scheduler state or work was not recovered")
        check(rpc(tick)["status"] == "NO_DUE"
              and query("select sum(run_count) from app_private.notification_simulation_schedules;") == "2",
              "Scheduler repeated a poll before due time")
        print("PASS: scheduler tenant contention, rollback recovery and cadence", flush=True)


    finally:
        for process in PROCESSES:
            if process.poll() is None:
                process.kill()
                process.communicate(timeout=5)
        query("drop database msgcallback_ci with (force);", "postgres")
    for table in ("app_private.notification_simulator_runs", "app_private.notification_simulator_callbacks",
                  "app_private.notification_dispatch_attempts", "app_private.notification_events",
                  "app_private.notification_simulation_schedules"):
        check(query("select count(*) from " + table + ";", "cls02_ci") == "0", "Baseline changed")


if __name__ == "__main__":
    main()
