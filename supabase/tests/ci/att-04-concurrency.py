"""ATT-04.4: independent finalization and correction races.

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
DB = "att04_ci"
ROOT = Path(__file__).resolve().parents[3]
OWNER = "00000000-0000-0000-0000-000000000001"
OWNER_SESSION = "00000000-0000-0000-0000-000000000002"
PROCESSES = []


def check(condition, message):
    if not condition:
        raise AssertionError(message)


def command(db=DB, name="att04_monitor"):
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


def start(name, actor, session, rpc):
    # rpc is constructed exclusively from CI-generated IDs and validated
    # synthetic tokens; never print raw SQL or token-bearing results.
    claims = json.dumps({"sub": actor, "role": "authenticated",
                         "session_id": session, "is_anonymous": False})
    sql = (
        "begin isolation level read committed;\n"
        "set local statement_timeout='30s';\n"
        "set local lock_timeout='20s';\n"
        "set local idle_in_transaction_session_timeout='60s';\n"
        "set local role authenticated;\n"
        f"set local request.jwt.claim.sub={sqlstr(actor)};\n"
        f"set local request.jwt.claims={sqlstr(claims)};\n"
        f"select {rpc}::text;\n"
        "select 'ATT04_READY';\n"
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
    check(process.returncode == 0, "Attendance session failed")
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
        "select exists(select 1 from pg_stat_activity where datname='att04_ci' "
        f"and application_name={sqlstr(name)} and state='idle in transaction' "
        "and query like '%ATT04_READY%');", [process], "first RPC to hold locks",
    )


def blocked(first_name, second_name, first, second):
    wait_for(
        "select exists(select 1 from pg_stat_activity w "
        "join pg_stat_activity h on h.pid=any(pg_blocking_pids(w.pid)) "
        f"where w.datname='att04_ci' and w.application_name={sqlstr(second_name)} "
        f"and h.application_name={sqlstr(first_name)});",
        [first, second], "second session blocked by first",
    )


def key():
    return str(uuid.uuid4())


def main():
    check(os.environ.get("GITHUB_ACTIONS") == "true"
          and re.fullmatch(r"[0-9a-f]{12,64}", CONTAINER) is not None,
          "CI service container required")
    check(query("select count(*) from app_private.attendance_records;", "cls02_ci") == "0",
          "Baseline attendance table not empty")
    query("create database att04_ci template cls02_ci;", "postgres")
    try:
        query((ROOT / "supabase/tests/ci/att-02-concurrency-fixtures.sql").read_text(encoding="utf-8"))
        query((ROOT / "supabase/tests/ci/att-04-concurrency-fixtures.sql").read_text(encoding="utf-8"))
        d = json.loads(query("""
          select jsonb_build_object(
           'ia',(select id from public.institutes where name='Allocation A'),
           'ib',(select id from public.institutes where name='Allocation B'),
           'ca',(select id from public.classes where class_code='ALLOC-A'),
           'cb',(select id from public.classes where class_code='ALLOC-B'),
           'sa',(select id from public.students where student_code='ALLOC-A'),
           'sa2',(select id from public.students where student_code='ALLOC-A2'),
           'sb',(select id from public.students where student_code='ALLOC-B'),
           'ma',(select m.id from public.institute_memberships m join public.institutes i on i.id=m.institute_id where i.name='Allocation A' and m.role='OWNER_ADMIN'),
           'mr',(select m.id from public.institute_memberships m join auth.users u on u.id=m.user_id where u.email='alloc-restricted@example.invalid'),
           'staff',(select id from auth.users where email='alloc-restricted@example.invalid'),
           'ss',(select s.id from auth.sessions s join auth.users u on u.id=s.user_id where u.email='alloc-restricted@example.invalid'),
           'ownerb',(select id from auth.users where email='alloc-owner-b@example.invalid'),
           'bs',(select s.id from auth.sessions s join auth.users u on u.id=s.user_id where u.email='alloc-owner-b@example.invalid'),
           'oa',(select o.id from public.fee_obligations o join public.students s on s.id=o.student_id join public.classes c on c.id=o.class_id where s.student_code='ALLOC-A' and c.class_code='ALLOC-A' and o.period_start=date_trunc('month',now() at time zone 'Asia/Colombo')::date),
           'oa2',(select o.id from public.fee_obligations o join public.students s on s.id=o.student_id join public.classes c on c.id=o.class_id where s.student_code='ALLOC-A2' and c.class_code='ALLOC-A' and o.period_start=date_trunc('month',now() at time zone 'Asia/Colombo')::date),
           'ob',(select o.id from public.fee_obligations o join public.students s on s.id=o.student_id where s.student_code='ALLOC-B' and o.period_start=date_trunc('month',now() at time zone 'Asia/Colombo')::date),
           'sess',(select id from public.sessions where venue_name='Scan past room'),
           'foreign_session',(select id from public.sessions where venue_name='Finalization CI foreign room'),
           'incomplete',(select id from public.sessions where venue_name='Finalization CI incomplete room'),
           'past_a',(select o.id from public.fee_obligations o join public.students s on s.id=o.student_id where s.student_code='ALLOC-A' and o.period_start=date_trunc('month',now() at time zone 'Asia/Colombo')::date-interval '1 month'),
           'past_a2',(select o.id from public.fee_obligations o join public.students s on s.id=o.student_id where s.student_code='ALLOC-A2' and o.period_start=date_trunc('month',now() at time zone 'Asia/Colombo')::date-interval '1 month')
          );
        """))
        def actor(name, rpc, who="owner"):
            identities = {"owner": (OWNER, OWNER_SESSION),
                          "staff": (d["staff"], d["ss"]),
                          "foreign": (d["ownerb"], d["bs"])}
            return start(name, *identities[who], rpc)

        def single(name, rpc, who="owner"):
            p = actor(name, rpc, who)
            ready(name, p)
            release(p)
            return finish(p)

        def pay(i, student, o, amount):
            return (f"public.record_cash_payment({uid(d[i])},{uid(d[student])},"
                    f"array[{uid(d[o])}],{uid(key())},{amount},'ATT04 CI fixture')")

        def scope(foreign=False, session=None):
            i, c, sess = ("ib", "cb", "foreign_session") if foreign else ("ia", "ca", "sess")
            return ",".join(uid(d[x]) for x in (i, c, session or sess))

        def preview(foreign=False):
            return f"public.preview_session_finalization({scope(foreign)})"

        def close(token, foreign=False):
            check(re.fullmatch(r"[0-9a-f]{64}", token) is not None, "Invalid preview")
            return f"public.finalize_session_attendance({scope(foreign)},{sqlstr(token)},true)"

        def correction(attendance, request, version, status, reason="Verified attendance"):
            check(status in ("PRESENT", "ABSENT"), "Invalid correction status")
            return (f"public.correct_session_attendance({scope()},{uid(attendance)},"
                    f"{uid(request)},{version},{sqlstr(status)},{sqlstr(reason)})")

        def expect(result, status):
            check(result.get("status") == status, f"Expected {status}, got {result.get('status')}")
            return result

        expect(single("pay_before_close", pay("ia", "sa", "past_a", 2000)), "CREATED")
        p = expect(single("preview_a", preview()), "PREVIEW")
        check(p["summary"] == {"roster_count": 2, "present_count": 0, "not_marked_count": 2, "absent_count": 0},
              "Unexpected A preview")
        remote = expect(single("preview_b", preview(True), "foreign"), "PREVIEW")
        token = p["confirmation_token"]

        # Rollback one finalizer while another actually waits. Commit the
        # waiting writer only; concurrent tenant B must be independent.
        a = actor("closure_rollback", close(token))
        ready("closure_rollback", a)
        b = actor("closure_wait", close(token), "staff")
        blocked("closure_rollback", "closure_wait", a, b)
        r_b = expect(single("independent_close", close(remote["confirmation_token"], True), "foreign"), "FINALIZED")
        check(r_b["summary"]["absent_count"] == 1, "Foreign roster mismatch")
        release(a, "rollback")
        rolled = expect(finish(a), "FINALIZED")
        ready("closure_wait", b)
        c = actor("closure_commit_wait", close(token))
        blocked("closure_wait", "closure_commit_wait", b, c)
        release(b)
        committed = expect(finish(b), "FINALIZED")
        release(c)
        concurrent_replay = expect(finish(c), "ALREADY_FINALIZED")
        check(concurrent_replay == dict(committed, status="ALREADY_FINALIZED", created=False), "Concurrent closure replay mismatch")
        check(committed["finalization_id"] != rolled["finalization_id"]
              and committed["finalised_by_membership_id"] == d["mr"]
              and committed["summary"]["absent_count"] == 2, "Rollback or actor mismatch")
        replay = expect(single("closure_replay", close(token)), "ALREADY_FINALIZED")
        check(replay == dict(committed, status="ALREADY_FINALIZED", created=False), "Closure replay mismatch")
        print("PASS: concurrent finalization rollback, independent tenant and replay", flush=True)

        # Force an incomplete privileged closure on another ended session.
        # The deferred constraint must reject commit, not just the API.
        try:
            query(f"""
            begin;
            update public.sessions set status='COMPLETED',finalised_at=clock_timestamp()
             where id={uid(d['incomplete'])};
            insert into app_private.session_finalizations(institute_id,class_id,session_id,finalised_by_membership_id,finalised_at,roster_manifest,confirmation_token)
            select s.institute_id,s.class_id,s.id,{uid(d['ma'])},s.finalised_at,
              app_private.finalization_manifest(s.institute_id,s.class_id,s.id,s.session_date),repeat('a',64)
             from public.sessions s where s.id={uid(d['incomplete'])};
            commit;
            """)
            raise AssertionError("Incomplete closure committed")
        except subprocess.CalledProcessError as e:
            check("23514" in e.stderr and "FINALIZATION_ROSTER_INCOMPLETE" in e.stderr,
                  "Wrong incomplete closure error")
        check(query(f"select count(*) from public.sessions where id={uid(d['incomplete'])} and finalised_at is not null;") == "0",
              "Incomplete closure survived")
        print("PASS: deferred roster completeness prevents incomplete commit", flush=True)

        reg_rpc = f"public.get_session_attendance_register({scope()})"
        initial = single("initial_register", reg_rpc)
        rows = {x["student_id"]: x for x in initial["items"]}
        paid_id = rows[d["sa"]]["attendance_id"]
        late_id = rows[d["sa2"]]["attendance_id"]
        check(initial["roster_frozen"] and all(x["attendance_status"] == "ABSENT" for x in rows.values()),
              "Closed roster mismatch")
        original = query("select jsonb_agg(to_jsonb(a) order by a.id) from app_private.attendance_records a;")
        closures = query("select jsonb_agg(to_jsonb(f) order by f.id) from app_private.session_finalizations f;")
        expect(single("late_payment", pay("ia", "sa2", "past_a2", 2000)), "CREATED")
        expect(single("late_payment_denied", correction(late_id, key(), 0, "PRESENT")), "PAYMENT_REQUIRED")
        print("PASS: payment after original closure cannot confer historical entitlement", flush=True)

        # Same actor/key concurrent retry must return the first event exactly.
        req = key()
        rpc = correction(paid_id, req, 0, "PRESENT")
        a = actor("corr_first", rpc)
        ready("corr_first", a)
        b = actor("corr_retry", rpc)
        blocked("corr_first", "corr_retry", a, b)
        release(a)
        first = expect(finish(a), "CORRECTED")
        release(b)
        retry = expect(finish(b), "EXISTING")
        check(retry["correction"] == first["correction"], "Same-key replay changed correction")
        expect(single("stale_version", correction(paid_id, key(), 0, "PRESENT"), "staff"), "VERSION_CHANGED")
        print("PASS: duplicate correction and stale version protection", flush=True)

        # Rollback leaves waiting correction free to claim the same version.
        a = actor("corr_rollback", correction(paid_id, key(), 1, "ABSENT"))
        ready("corr_rollback", a)
        b = actor("corr_wait", correction(paid_id, key(), 1, "ABSENT"), "staff")
        blocked("corr_rollback", "corr_wait", a, b)
        release(a, "rollback")
        discarded = expect(finish(a), "CORRECTED")
        release(b)
        second = expect(finish(b), "CORRECTED")
        check(second["correction"]["id"] != discarded["correction"]["id"]
              and second["correction"]["version"] == 2
              and second["correction"]["corrected_by_membership_id"] == d["mr"], "Rollback changed winner")
        print("PASS: correction rollback and first committed version", flush=True)

        # A read holds the institute lock; auth expiry while waiting must
        # be checked before the correction (not merely at RPC entry).
        a = actor("auth_holder", reg_rpc)
        ready("auth_holder", a)
        b = actor("auth_waiter", correction(paid_id, key(), 2, "PRESENT"), "staff")
        blocked("auth_holder", "auth_waiter", a, b)
        query(f"update auth.sessions set not_after=clock_timestamp() where id={uid(d['ss'])};")
        release(a)
        finish(a)
        finish(b, ("42501", "Active session required"))
        query(f"update auth.sessions set not_after=null where id={uid(d['ss'])};")
        print("PASS: post-lock live authorization", flush=True)

        # Force a specific audit insertion failure; retry after removal.
        query("alter table public.audit_events add constraint att04_forced_failure check(action<>'CORRECT_ATTENDANCE') not valid;")
        req3 = key()
        rpc3 = correction(paid_id, req3, 2, "PRESENT")
        a = actor("corr_audit_fail", rpc3)
        finish(a, ("23514", "att04_forced_failure"))
        query("alter table public.audit_events drop constraint att04_forced_failure;")
        check(query("select count(*) from app_private.attendance_corrections;") == "2", "Audit failure leaked correction")

        a = actor("corr_commit", rpc3)
        ready("corr_commit", a)
        b = actor("register_wait", reg_rpc, "staff")
        blocked("corr_commit", "register_wait", a, b)
        release(a)
        third = expect(finish(a), "CORRECTED")
        release(b)
        final = finish(b)
        check(third["correction"]["version"] == 3 and final["summary"]["present_count"] == 1
              and final["summary"]["absent_count"] == 1 and final["summary"]["roster_count"] == 2, "Effective register mismatch")
        final_rows = {x["student_id"]: x for x in final["items"]}
        check(final_rows[d["sa"]]["original_attendance_status"] == "ABSENT"
              and final_rows[d["sa"]]["attendance_status"] == "PRESENT"
              and final_rows[d["sa"]]["correction_version"] == 3
              and final_rows[d["sa2"]]["payment_status"] == "PAID"
              and final_rows[d["sa2"]]["attendance_status"] == "ABSENT", "Register lost historical distinction")
        check(query("select jsonb_agg(to_jsonb(a) order by a.id) from app_private.attendance_records a;") == original
              and query("select jsonb_agg(to_jsonb(f) order by f.id) from app_private.session_finalizations f;") == closures,
              "Original evidence modified")
        totals = json.loads(query("""
          select jsonb_build_object(
          'payments',(select count(*) from public.payment_transactions),
          'allocations',(select count(*) from public.payment_allocations),
          'cash',(select sum(amount) from public.payment_transactions),
          'allocated',(select sum(amount) from public.payment_allocations),
          'cards',(select count(*) from app_private.class_card_tokens),
          'closures',(select count(*) from app_private.session_finalizations),
          'attendance',(select count(*) from app_private.attendance_records),
          'corrections',(select count(*) from app_private.attendance_corrections),
          'absence_audits',(select count(*) from public.audit_events where action='RECORD_ABSENCE'),
          'closure_audits',(select count(*) from public.audit_events where action='FINALIZE_SESSION_ATTENDANCE'),
          'correction_audits',(select count(*) from public.audit_events where action='CORRECT_ATTENDANCE'),
          'audits',(select count(*) from public.audit_events),
          'mismatches',(select count(*) from app_private.attendance_corrections x where
             (select count(*) from public.audit_events e where e.institute_id=x.institute_id and e.entity_id=x.attendance_id
              and e.action='CORRECT_ATTENDANCE' and e.actor_membership_id=x.corrected_by_membership_id and e.reason=x.reason
              and e.after_data=(to_jsonb(x)-'request_id')||jsonb_build_object('effective_status',x.to_status))<>1));
        """))
        check(totals == {"payments": 2, "allocations": 2, "cash": 4000, "allocated": 4000,
                         "cards": 0, "closures": 2, "attendance": 3, "corrections": 3,
                         "absence_audits": 3, "closure_audits": 2, "correction_audits": 3, "audits": 10, "mismatches": 0},
              "Finalization/correction reconciliation failed")
        print("PASS: audit rollback, waiting register and immutable evidence reconciliation", flush=True)
        if os.environ.get("ATT_NOTIFICATION_ACCEPTANCE") == "YES":
            evidence = json.loads(query("""
              select jsonb_build_object(
              'attendance_events',(select count(*) from app_private.notification_events where event_type in ('ATTENDANCE_PRESENT','ATTENDANCE_ABSENT')),
              'payment_events',(select count(*) from app_private.notification_events where event_type='PAYMENT_CONFIRMED'),
              'mismatches',(select count(*) from app_private.attendance_records a where
                (select count(*) from app_private.notification_events e join app_private.notification_deliveries d on d.institute_id=e.institute_id and d.event_id=e.id
                 where e.institute_id=a.institute_id and e.attendance_id=a.id and e.event_type='ATTENDANCE_'||a.status and e.source_actor_membership_id=a.recorded_by_membership_id and d.student_id=a.student_id
                   and d.initial_status='SUPPRESSED' and d.initial_failure_code='PREFERENCE_DISABLED')<>1),
              'attempts',(select count(*) from app_private.notification_dispatch_attempts));
            """))
            check(evidence == {"attendance_events": 3, "payment_events": 2, "mismatches": 0, "attempts": 0},
                  "Automatic notification capture concurrency reconciliation failed")
            print("PASS: notification capture committed exactly once per attendance and payment, no attempts", flush=True)
    finally:
        for process in PROCESSES:
            if process.poll() is None:
                process.kill()
                process.communicate(timeout=5)
        query("drop database att04_ci with (force);", "postgres")
    for table in ("app_private.attendance_records", "app_private.session_finalizations",
                  "app_private.attendance_corrections", "public.payment_transactions", "app_private.class_card_tokens"):
        check(query("select count(*) from " + table + ";", "cls02_ci") == "0", "Baseline changed")


if __name__ == "__main__":
    main()
