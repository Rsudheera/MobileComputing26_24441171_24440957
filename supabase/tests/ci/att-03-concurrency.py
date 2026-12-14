"""ATT-03.3: independent manual/QR attendance races.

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
DB = "att03_ci"
ROOT = Path(__file__).resolve().parents[3]
OWNER = "00000000-0000-0000-0000-000000000001"
OWNER_SESSION = "00000000-0000-0000-0000-000000000002"
PROCESSES = []


def check(condition, message):
    if not condition:
        raise AssertionError(message)


def command(db=DB, name="att03_monitor"):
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
        "select 'ATT03_READY';\n"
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
        "select exists(select 1 from pg_stat_activity where datname='att03_ci' "
        f"and application_name={sqlstr(name)} and state='idle in transaction' "
        "and query like '%ATT03_READY%');", [process], "first RPC to hold locks",
    )


def blocked(first_name, second_name, first, second):
    wait_for(
        "select exists(select 1 from pg_stat_activity w "
        "join pg_stat_activity h on h.pid=any(pg_blocking_pids(w.pid)) "
        f"where w.datname='att03_ci' and w.application_name={sqlstr(second_name)} "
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
    query("create database att03_ci template cls02_ci;", "postgres")
    try:
        query((ROOT / "supabase/tests/ci/att-02-concurrency-fixtures.sql").read_text(encoding="utf-8"))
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
           'sess',(select id from public.sessions where venue_name='Attendance CI room'),
           'foreign_session',(select id from public.sessions where venue_name='Attendance CI foreign room')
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
                    f"array[{uid(d[o])}],{uid(key())},{amount},'ATT03 CI fixture')")

        def issue(i, o):
            return f"public.issue_class_card({uid(d[i])},{uid(d[o])})"

        def record(token, method="QR_SCAN", foreign=False):
            check(re.fullmatch(r"[0-9a-f]{64}", token) is not None, "Malformed synthetic token")
            check(method in ("QR_SCAN", "TOKEN_INPUT"), "Invalid test method")
            i, c, sess = ("ib", "cb", "foreign_session") if foreign else ("ia", "ca", "sess")
            return (f"public.record_card_attendance({uid(d[i])},{uid(d[c])},"
                    f"{uid(d[sess])},{sqlstr(token)},{sqlstr(method)})")

        def change(card, operation, reason):
            return f"public.change_class_card({uid(d['ia'])},{uid(card)},{sqlstr(operation)},{sqlstr(reason)})"

        def expect(r, status):
            check(r.get("status") == status, "Unexpected attendance outcome: " + str(r.get("status")))
            success = status in ("RECORDED", "ALREADY_MARKED")
            check(r.get("recorded") is success and r.get("valid") is success
                  and r.get("created") is (status == "RECORDED"), "Incorrect response flags")
            if success:
                check(r["attendance"]["status"] == "PRESENT", "Invalid attendance status")
                return r["attendance"]
            check(r.get("attendance") is None and set(r) == {
                "status", "valid", "binding", "recorded", "created", "attendance"
            } and r.get("binding") is False, "Rejected write leaked details")
            return None

        def manual(student="sa", reason="CARD_NOT_AVAILABLE", foreign=False):
            i, c, sess = ("ib", "cb", "foreign_session") if foreign else ("ia", "ca", "sess")
            check(reason in ("CARD_NOT_AVAILABLE", "CARD_NOT_ISSUED", "CARD_UNREADABLE"), "Invalid test reason")
            return (f"public.record_manual_attendance({uid(d[i])},{uid(d[c])},"
                    f"{uid(d[sess])},{uid(d[student])},{sqlstr(reason)})")

        # Unpaid manual check-in cannot be used as a fee override.
        expect(single("manual_unpaid", manual()), "PAYMENT_REQUIRED")
        for i, student, o, amount, who in (
            ("ia", "sa", "oa", 2000, "owner"),
            ("ia", "sa2", "oa2", 2000, "owner"),
            ("ib", "sb", "ob", 9000, "foreign"),
        ):
            check(single("manual_pay", pay(i, student, o, amount), who)["status"] == "CREATED", "Payment fixture failed")
        one = single("manual_issue1", issue("ia", "oa"))
        two = single("manual_issue2", issue("ia", "oa2"))
        check(one["status"] == two["status"] == "CREATED", "Card fixture failed")
        t1, t2 = one["qr_token"], two["qr_token"]

        # QR writer holds the institute lock; waiting manual writer must
        # return the original QR record without replacing its card or actor.
        a = actor("qr_first", record(t1))
        ready("qr_first", a)
        b = actor("manual_wait", manual(), "staff")
        blocked("qr_first", "manual_wait", a, b)
        # Independent institute has no issued card. Force an audit error
        # later on A2, but first prove B can record without A's lock.
        remote = expect(single("manual_independent", manual("sb", "CARD_NOT_ISSUED", True), "foreign"), "RECORDED")
        check(remote["institute_id"] == d["ib"] and remote["card_id"] is None
              and remote["method"] == "MANUAL_ROSTER", "Independent manual write wrong")
        release(a)
        qr_original = expect(finish(a), "RECORDED")
        release(b)
        check(expect(finish(b), "ALREADY_MARKED") == qr_original
              and qr_original["card_id"] == one["card_id"]
              and qr_original["recorded_by_membership_id"] == d["ma"], "Manual duplicate changed QR row")
        print("PASS: QR-first race and independent cardless attendance", flush=True)

        # A manual transaction that rolls back must not leave a row or audit.
        # Waiting QR writer is also rolled back so the reverse commit race
        # can be exercised on the same student with no extra paid fixtures.
        a = actor("manual_rollback", manual("sa2", "CARD_UNREADABLE"), "staff")
        ready("manual_rollback", a)
        b = actor("qr_after_rollback", record(t2))
        blocked("manual_rollback", "qr_after_rollback", a, b)
        release(a, "rollback")
        rolled_manual = expect(finish(a), "RECORDED")
        ready("qr_after_rollback", b)
        release(b, "rollback")
        rolled_qr = expect(finish(b), "RECORDED")
        check(rolled_qr["id"] != rolled_manual["id"], "Rollback reused row")
        check(query("select count(*) from app_private.attendance_records where student_id=" + uid(d["sa2"]) + ";") == "0",
              "Rolled-back attendance persisted")

        # Audit insertion fails in an isolated transaction. Check the
        # precise constraint name, not any arbitrary error.
        query("alter table public.audit_events add constraint att03_forced_failure check(action<>'RECORD_MANUAL_ATTENDANCE') not valid;")
        a = actor("manual_audit_fail", manual("sa2"), "staff")
        finish(a, ("23514", "att03_forced_failure"))
        query("alter table public.audit_events drop constraint att03_forced_failure;")
        check(query("select count(*) from app_private.attendance_records where student_id=" + uid(d["sa2"]) + ";") == "0",
              "Failed audit left attendance")
        print("PASS: rollback and atomic manual audit failure", flush=True)

        a = actor("manual_first", manual("sa2", "CARD_UNREADABLE"), "staff")
        ready("manual_first", a)
        b = actor("qr_wait", record(t2))
        blocked("manual_first", "qr_wait", a, b)
        release(a)
        manual_original = expect(finish(a), "RECORDED")
        release(b)
        check(expect(finish(b), "ALREADY_MARKED") == manual_original
              and manual_original["method"] == "MANUAL_ROSTER"
              and manual_original["card_id"] is None
              and manual_original["recorded_by_membership_id"] == d["mr"], "QR duplicate changed manual row")
        print("PASS: manual-first race preserves cardless record and recorder", flush=True)

        # Revoke the QR token while a manual duplicate is waiting. Payment
        # entitlement is unchanged, so manual returns the original row.
        a = actor("manual_revoke", change(one["card_id"], "REVOKE", "COMPROMISED"))
        ready("manual_revoke", a)
        b = actor("manual_wait_revoke", manual(), "staff")
        blocked("manual_revoke", "manual_wait_revoke", a, b)
        release(a)
        check(finish(a)["status"] == "REVOKED", "Revocation failed")
        release(b)
        check(expect(finish(b), "ALREADY_MARKED") == qr_original, "Manual duplicate after revocation changed row")
        expect(single("qr_revoked", record(t1)), "REVOKED")
        print("PASS: token revocation does not cancel settled entitlement", flush=True)

        # Expired auth session after waiting must deny even a duplicate.
        a = actor("manual_auth_holder", manual())
        ready("manual_auth_holder", a)
        b = actor("manual_auth_waiter", manual(), "staff")
        blocked("manual_auth_holder", "manual_auth_waiter", a, b)
        query(f"update auth.sessions set not_after=clock_timestamp() where id={uid(d['ss'])};")
        release(a)
        check(expect(finish(a), "ALREADY_MARKED") == qr_original, "Holder changed")
        finish(b, ("42501", "Active session required"))
        query(f"update auth.sessions set not_after=null where id={uid(d['ss'])};")
        print("PASS: waiting manual writer rechecks live authorization", flush=True)

        # Register reads use the same institute lock and expose a consistent
        # view of committed state, with payment separate from attendance.
        register = f"public.get_session_attendance_register({uid(d['ia'])},{uid(d['ca'])},{uid(d['sess'])})"
        a = actor("register_holder", manual())
        ready("register_holder", a)
        b = actor("register_waiter", register, "staff")
        blocked("register_holder", "register_waiter", a, b)
        release(a)
        check(expect(finish(a), "ALREADY_MARKED") == qr_original, "Holder changed attendance")
        release(b)
        r = finish(b)
        check(r["summary"]["roster_count"] == 2 and r["summary"]["present_count"] == 2
              and r["summary"]["not_marked_count"] == 0, "Register totals mismatch")
        rows = {row["student_id"]: row for row in r["items"]}
        check(rows[d["sa"]]["method"] == "QR_SCAN" and rows[d["sa"]]["card_id"] == one["card_id"]
              and rows[d["sa2"]]["method"] == "MANUAL_ROSTER" and rows[d["sa2"]]["card_id"] is None
              and all(row["payment_status"] == "PAID" for row in rows.values()), "Register lost original metadata")
        totals = json.loads(query("""
          select jsonb_build_object(
          'headers',(select count(*) from public.payment_transactions),
          'allocations',(select count(*) from public.payment_allocations),
          'cash',(select sum(amount) from public.payment_transactions),
          'allocated',(select sum(amount) from public.payment_allocations),
          'cards',(select count(*) from app_private.class_card_tokens),
          'active',(select count(*) from app_private.class_card_tokens where lifecycle_status='ACTIVE'),
          'attendance',(select count(*) from app_private.attendance_records),
          'qr_audits',(select count(*) from public.audit_events where action='RECORD_CARD_ATTENDANCE'),
          'manual_audits',(select count(*) from public.audit_events where action='RECORD_MANUAL_ATTENDANCE'),
          'audit_mismatches',(select count(*) from app_private.attendance_records a where
            (select count(*) from public.audit_events e where e.institute_id=a.institute_id and e.entity_id=a.id
             and e.actor_membership_id=a.recorded_by_membership_id and
             ((a.method='QR_SCAN' and e.action='RECORD_CARD_ATTENDANCE' and e.after_data=to_jsonb(a)) or
              (a.method='MANUAL_ROSTER' and e.action='RECORD_MANUAL_ATTENDANCE'
               and e.after_data=to_jsonb(a)||jsonb_build_object('manual_reason',
                 case when a.card_id is null and a.student_id=(select id from public.students where student_code='ALLOC-B')
                   then 'CARD_NOT_ISSUED' else 'CARD_UNREADABLE' end))))<>1),
          'audits',(select count(*) from public.audit_events));
        """))
        check(totals == {"headers": 3, "allocations": 3, "cash": 13000, "allocated": 13000,
                         "cards": 2, "active": 1, "attendance": 3, "qr_audits": 1,
                         "manual_audits": 2, "audit_mismatches": 0, "audits": 9},
              "Manual/QR reconciliation failed")
        print("PASS: register, attendance, audit and financial reconciliation", flush=True)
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
            check(evidence == {"attendance_events": 3, "payment_events": 3, "mismatches": 0, "attempts": 0},
                  "Automatic notification capture concurrency reconciliation failed")
            print("PASS: notification capture committed exactly once per attendance and payment, no attempts", flush=True)
    finally:
        for process in PROCESSES:
            if process.poll() is None:
                process.kill()
                process.communicate(timeout=5)
        query("drop database att03_ci with (force);", "postgres")
    check(query("select count(*) from app_private.attendance_records;", "cls02_ci") == "0",
          "Baseline attendance modified")
    check(query("select count(*) from public.payment_transactions;", "cls02_ci") == "0",
          "Baseline payment modified")
    check(query("select count(*) from app_private.class_card_tokens;", "cls02_ci") == "0",
          "Baseline cards modified")


if __name__ == "__main__":
    main()
