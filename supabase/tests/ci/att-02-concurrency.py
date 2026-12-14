"""ATT-02.3: deterministic independent-session attendance tests.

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
DB = "att02_ci"
ROOT = Path(__file__).resolve().parents[3]
OWNER = "00000000-0000-0000-0000-000000000001"
OWNER_SESSION = "00000000-0000-0000-0000-000000000002"
PROCESSES = []


def check(condition, message):
    if not condition:
        raise AssertionError(message)


def command(db=DB, name="att02_monitor"):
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
        "select 'ATT02_READY';\n"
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
        "select exists(select 1 from pg_stat_activity where datname='att02_ci' "
        f"and application_name={sqlstr(name)} and state='idle in transaction' "
        "and query like '%ATT02_READY%');", [process], "first RPC to hold locks",
    )


def blocked(first_name, second_name, first, second):
    wait_for(
        "select exists(select 1 from pg_stat_activity w "
        "join pg_stat_activity h on h.pid=any(pg_blocking_pids(w.pid)) "
        f"where w.datname='att02_ci' and w.application_name={sqlstr(second_name)} "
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
    query("create database att02_ci template cls02_ci;", "postgres")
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
                    f"array[{uid(d[o])}],{uid(key())},{amount},'ATT02 CI fixture')")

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

        for i, student, o, amount, who in (
            ("ia", "sa", "oa", 2000, "owner"),
            ("ia", "sa2", "oa2", 2000, "owner"),
            ("ib", "sb", "ob", 9000, "foreign"),
        ):
            check(single("att_pay", pay(i, student, o, amount), who)["status"] == "CREATED", "Payment fixture failed")
        one = single("att_issue1", issue("ia", "oa"))
        two = single("att_issue2", issue("ia", "oa2"))
        other = single("att_issue_b", issue("ib", "ob"), "foreign")
        check(all(x["status"] == "CREATED" for x in (one, two, other)), "Card fixture failed")
        t1, t2 = one["qr_token"], two["qr_token"]

        a = actor("att_first", record(t1))
        ready("att_first", a)
        b = actor("att_duplicate", record(t1, "TOKEN_INPUT"), "staff")
        blocked("att_first", "att_duplicate", a, b)
        # A separate institute must actually write while A is locked.
        remote = expect(single("att_independent", record(other["qr_token"], foreign=True), "foreign"), "RECORDED")
        check(remote["institute_id"] == d["ib"], "Independent tenant wrong")
        release(a)
        original = expect(finish(a), "RECORDED")
        release(b)
        duplicate = expect(finish(b), "ALREADY_MARKED")
        check(duplicate == original and original["recorded_by_membership_id"] == d["ma"]
              and original["method"] == "QR_SCAN", "Concurrent duplicate changed original")
        print("PASS: concurrent duplicate, original fields and independent tenant", flush=True)

        # Roll back the first write and allow waiting staff to create instead.
        a = actor("att_rollback", record(t2))
        ready("att_rollback", a)
        b = actor("att_after_rollback", record(t2, "TOKEN_INPUT"), "staff")
        blocked("att_rollback", "att_after_rollback", a, b)
        release(a, "rollback")
        rolled = expect(finish(a), "RECORDED")
        release(b)
        retained = expect(finish(b), "RECORDED")
        check(retained["id"] != rolled["id"] and retained["method"] == "TOKEN_INPUT"
              and retained["recorded_by_membership_id"] == d["mr"], "Rollback retry wrong")
        check(query(f"select count(*) from app_private.attendance_records where id={uid(rolled['id'])};") == "0",
              "Rolled-back row survived")
        print("PASS: rollback and waiting recorder", flush=True)

        # Replacement visibility: old token must not return historical metadata
        # after commit, while successor returns the exact original check-in.
        for rollback in (True, False):
            a = actor("att_replace", change(one["card_id"], "REPLACE", "LOST"))
            ready("att_replace", a)
            b = actor("att_wait_replace", record(t1), "staff")
            blocked("att_replace", "att_wait_replace", a, b)
            release(a, "rollback" if rollback else "commit")
            replacement = finish(a)
            check(replacement["status"] == "REPLACED", "Replacement failed")
            release(b)
            response = expect(finish(b), "ALREADY_MARKED" if rollback else "REPLACED")
            if rollback:
                check(response == original, "Rolled-back replacement changed attendance")
        current = replacement["qr_token"]
        check(expect(single("att_successor", record(current)), "ALREADY_MARKED") == original,
              "Successor altered historical card")
        print("PASS: replacement commit/rollback and preserved card reference", flush=True)

        # Expiry/deletion while waiting must also block duplicate reads.
        for label, invalidate, restore in (
            ("expired", f"update auth.sessions set not_after=clock_timestamp() where id={uid(d['ss'])};",
             f"update auth.sessions set not_after=null where id={uid(d['ss'])};"),
            ("deleted", f"delete from auth.sessions where id={uid(d['ss'])};",
             f"insert into auth.sessions(id,user_id) values({uid(d['ss'])},{uid(d['staff'])});"),
        ):
            a = actor("att_auth_holder", record(current))
            ready("att_auth_holder", a)
            b = actor("att_auth_waiter", record(current), "staff")
            blocked("att_auth_holder", "att_auth_waiter", a, b)
            query(invalidate)
            release(a)
            check(expect(finish(a), "ALREADY_MARKED") == original, "Holder response changed")
            finish(b, ("42501", "Active session required"))
            query(restore)
            print("PASS: waiting session " + label, flush=True)

        a = actor("att_revoke", change(two["card_id"], "REVOKE", "COMPROMISED"))
        ready("att_revoke", a)
        b = actor("att_wait_revoke", record(t2), "staff")
        blocked("att_revoke", "att_wait_revoke", a, b)
        release(a)
        check(finish(a)["status"] == "REVOKED", "Revocation failed")
        release(b)
        expect(finish(b), "REVOKED")
        print("PASS: revoked card cannot retrieve or duplicate attendance", flush=True)

        totals = json.loads(query("""
          select jsonb_build_object(
          'headers',(select count(*) from public.payment_transactions),
          'allocations',(select count(*) from public.payment_allocations),
          'cash',(select sum(amount) from public.payment_transactions),
          'allocated',(select sum(amount) from public.payment_allocations),
          'cards',(select count(*) from app_private.class_card_tokens),
          'active',(select count(*) from app_private.class_card_tokens where lifecycle_status='ACTIVE'),
          'attendance',(select count(*) from app_private.attendance_records),
          'audit_mismatches',(select count(*) from app_private.attendance_records a where
            (select count(*) from public.audit_events e where e.institute_id=a.institute_id and e.entity_id=a.id
             and e.action='RECORD_CARD_ATTENDANCE' and e.actor_membership_id=a.recorded_by_membership_id and e.after_data=to_jsonb(a))<>1),
          'attendance_audits',(select count(*) from public.audit_events where action='RECORD_CARD_ATTENDANCE'),
          'audits',(select count(*) from public.audit_events));
        """))
        check(totals == {"headers": 3, "allocations": 3, "cash": 13000, "allocated": 13000,
                         "cards": 4, "active": 2, "attendance": 3, "audit_mismatches": 0,
                         "attendance_audits": 3, "audits": 11}, "Attendance reconciliation failed")
        print("PASS: attendance, audit and financial reconciliation", flush=True)
    finally:
        for process in PROCESSES:
            if process.poll() is None:
                process.kill()
                process.communicate(timeout=5)
        query("drop database att02_ci with (force);", "postgres")
    check(query("select count(*) from app_private.attendance_records;", "cls02_ci") == "0",
          "Baseline attendance modified")
    check(query("select count(*) from public.payment_transactions;", "cls02_ci") == "0",
          "Baseline payment modified")
    check(query("select count(*) from app_private.class_card_tokens;", "cls02_ci") == "0",
          "Baseline cards modified")


if __name__ == "__main__":
    main()
