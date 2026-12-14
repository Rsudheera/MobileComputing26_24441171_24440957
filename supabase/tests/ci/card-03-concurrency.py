"""CARD-03.2: deterministic independent-session scan safety tests.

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
DB = "card03_ci"
ROOT = Path(__file__).resolve().parents[3]
OWNER = "00000000-0000-0000-0000-000000000001"
OWNER_SESSION = "00000000-0000-0000-0000-000000000002"
PROCESSES = []


def check(condition, message):
    if not condition:
        raise AssertionError(message)


def command(db=DB, name="card03_monitor"):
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
        "select 'CARD03_READY';\n"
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
    check(process.returncode == 0, "Card session failed")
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
        "select exists(select 1 from pg_stat_activity where datname='card03_ci' "
        f"and application_name={sqlstr(name)} and state='idle in transaction' "
        "and query like '%CARD03_READY%');", [process], "first RPC to hold locks",
    )


def blocked(first_name, second_name, first, second):
    wait_for(
        "select exists(select 1 from pg_stat_activity w "
        "join pg_stat_activity h on h.pid=any(pg_blocking_pids(w.pid)) "
        f"where w.datname='card03_ci' and w.application_name={sqlstr(second_name)} "
        f"and h.application_name={sqlstr(first_name)});",
        [first, second], "second session blocked by first",
    )


def key():
    return str(uuid.uuid4())


def main():
    check(os.environ.get("GITHUB_ACTIONS") == "true"
          and re.fullmatch(r"[0-9a-f]{12,64}", CONTAINER) is not None,
          "CI service container required")
    check(query("select current_database();", "cls02_ci") == "cls02_ci",
          "Unexpected baseline database")
    check(query("select count(*) from app_private.class_card_tokens;", "cls02_ci") == "0",
          "Expected empty disposable baseline card table")
    query("create database card03_ci template cls02_ci;", "postgres")
    try:
        query((ROOT / "supabase/tests/ci/card-03-concurrency-fixtures.sql").read_text(encoding="utf-8"))
        d = json.loads(query("""
          select jsonb_build_object(
           'ia',(select id from public.institutes where name='Allocation A'),
           'ib',(select id from public.institutes where name='Allocation B'),
           'sa',(select id from public.students where student_code='ALLOC-A'),
           'sb',(select id from public.students where student_code='ALLOC-B'),
           'ca',(select id from public.classes where class_code='ALLOC-A'),
           'cb',(select id from public.classes where class_code='ALLOC-B'),
           'staff',(select id from auth.users where email='alloc-restricted@example.invalid'),
           'ss',(select s.id from auth.sessions s join auth.users u on u.id=s.user_id where u.email='alloc-restricted@example.invalid'),
           'ownerb',(select id from auth.users where email='alloc-owner-b@example.invalid'),
           'bs',(select s.id from auth.sessions s join auth.users u on u.id=s.user_id where u.email='alloc-owner-b@example.invalid'),
           'oa',(select o.id from public.fee_obligations o join public.students s on s.id=o.student_id join public.classes c on c.id=o.class_id
                 where s.student_code='ALLOC-A' and c.class_code='ALLOC-A'),
           'ob',(select o.id from public.fee_obligations o join public.students s on s.id=o.student_id where s.student_code='ALLOC-B'),
           'sess',(select id from public.sessions where venue_name='Scan room' and status='SCHEDULED' order by starts_at limit 1),
           'foreign_session',(select id from public.sessions where venue_name='Scan foreign room')
          );
        """))
        def owner(name, rpc):
            return start(name, OWNER, OWNER_SESSION, rpc)

        def staff(name, rpc):
            return start(name, d["staff"], d["ss"], rpc)

        def single(name, rpc, foreign=False):
            p = start(name, d["ownerb"] if foreign else OWNER,
                      d["bs"] if foreign else OWNER_SESSION, rpc)
            ready(name, p)
            release(p)
            return finish(p)

        def pay(institute, student, obligation, amount):
            return (f"public.record_cash_payment({uid(institute)},{uid(student)},"
                    f"array[{uid(obligation)}],{uid(key())},{amount},'CARD03 CI fixture')")

        def issue(institute, obligation):
            return f"public.issue_class_card({uid(institute)},{uid(obligation)})"

        def scan(token, foreign=False):
            check(re.fullmatch(r"[0-9a-f]{64}", token) is not None, "Invalid synthetic token")
            i, c, sess = ("ib", "cb", "foreign_session") if foreign else ("ia", "ca", "sess")
            return f"public.validate_class_card({uid(d[i])},{uid(d[c])},{uid(d[sess])},{sqlstr(token)})"

        def change(card, operation, reason):
            check(operation in ("REPLACE", "REVOKE"), "Invalid test operation")
            return f"public.change_class_card({uid(d['ia'])},{uid(card)},{sqlstr(operation)},{sqlstr(reason)})"

        def expect(r, status):
            check(r["status"] == status, "Unexpected scan status: " + str(r.get("status")))
            check(r.get("binding") is False, "Scan result incorrectly binding")
            check(r.get("valid") is (status == "VALID"), "Scan validity mismatch")
            if status != "VALID":
                check(set(r) == {"status", "valid", "binding"}, "Rejection disclosed metadata")

        check(single("card03_pay_a", pay(d["ia"], d["sa"], d["oa"], 1200))["status"] == "CREATED", "Payment fixture A failed")
        check(single("card03_pay_b", pay(d["ib"], d["sb"], d["ob"], 9000), True)["status"] == "CREATED", "Payment fixture B failed")
        original = single("card03_issue_a", issue(d["ia"], d["oa"]))
        foreign = single("card03_issue_b", issue(d["ib"], d["ob"]), True)
        check(original["status"] == foreign["status"] == "CREATED", "Issuance fixtures failed")
        token = original["qr_token"]
        card = original["card_id"]

        # Both scans serialize in one institute, but an independent institute
        # can validate while the first retains the lock.
        a = owner("card03_scan_a", scan(token))
        ready("card03_scan_a", a)
        b = staff("card03_scan_b", scan(token))
        blocked("card03_scan_a", "card03_scan_b", a, b)
        expect(single("card03_independent", scan(foreign["qr_token"], True), True), "VALID")
        release(a)
        expect(finish(a), "VALID")
        release(b)
        expect(finish(b), "VALID")
        print("PASS: same-institute serialization and independent tenant", flush=True)

        # A rolled-back replacement must leave the original valid; a committed
        # replacement must invalidate it for a waiting scan.
        for rollback in (True, False):
            a = owner("card03_replace", change(card, "REPLACE", "LOST"))
            ready("card03_replace", a)
            b = staff("card03_wait_replace", scan(token))
            blocked("card03_replace", "card03_wait_replace", a, b)
            release(a, "rollback" if rollback else "commit")
            replacement = finish(a)
            check(replacement["status"] == "REPLACED", "Replacement RPC failed")
            release(b)
            expect(finish(b), "VALID" if rollback else "REPLACED")
            if rollback:
                check(query(f"select count(*) from app_private.class_card_tokens where id={uid(replacement['card_id'])};") == "0",
                      "Rolled-back card persisted")
        new_token = replacement["qr_token"]
        new_card = replacement["card_id"]
        expect(single("card03_successor", scan(new_token)), "VALID")
        print("PASS: replacement commit and rollback visibility", flush=True)

        # Invalidate the actual waiting scanner's session using a third
        # connection, while owner holds the institute lock.
        for label, invalidate, restore in (
            ("deleted_session",
             f"delete from auth.sessions where id={uid(d['ss'])};",
             f"insert into auth.sessions(id,user_id) values({uid(d['ss'])},{uid(d['staff'])});"),
            ("expired_session",
             f"update auth.sessions set not_after=clock_timestamp() where id={uid(d['ss'])};",
             f"update auth.sessions set not_after=null where id={uid(d['ss'])};"),
        ):
            a = owner("card03_auth_holder", scan(new_token))
            ready("card03_auth_holder", a)
            b = staff("card03_auth_waiter", scan(new_token))
            blocked("card03_auth_holder", "card03_auth_waiter", a, b)
            query(invalidate)
            release(a)
            expect(finish(a), "VALID")
            finish(b, ("42501", "Active session required"))
            query(restore)
            print("PASS:", label, flush=True)

        # Supported cancellation RPC locks the same institute; no stale
        # session eligibility is returned after its commit.
        payload = json.dumps({"class_id": d["ca"], "session_id": d["sess"],
                              "reason": "Synthetic CARD03 CI cancellation"})
        cancel = f"public.class_operation({uid(d['ia'])},'CANCEL_SESSION',{sqlstr(payload)}::jsonb)"
        a = owner("card03_cancel", cancel)
        ready("card03_cancel", a)
        b = staff("card03_cancel_waiter", scan(new_token))
        blocked("card03_cancel", "card03_cancel_waiter", a, b)
        release(a, "rollback")
        finish(a)
        release(b)
        expect(finish(b), "VALID")
        # Revoke first so it can be tested on a still-open session.
        a = owner("card03_revoke", change(new_card, "REVOKE", "COMPROMISED"))
        ready("card03_revoke", a)
        b = staff("card03_revoke_waiter", scan(new_token))
        blocked("card03_revoke", "card03_revoke_waiter", a, b)
        release(a)
        check(finish(a)["status"] == "REVOKED", "Revocation RPC failed")
        release(b)
        expect(finish(b), "REVOKED")
        a = owner("card03_cancel_commit", cancel)
        ready("card03_cancel_commit", a)
        b = staff("card03_cancel_waiter2", scan(new_token))
        blocked("card03_cancel_commit", "card03_cancel_waiter2", a, b)
        release(a)
        finish(a)
        release(b)
        expect(finish(b), "SESSION_NOT_OPEN")
        print("PASS: revocation and cancellation visibility", flush=True)
        totals = json.loads(query("""
          select jsonb_build_object(
          'headers',(select count(*) from public.payment_transactions),
          'allocations',(select count(*) from public.payment_allocations),
          'cash',(select sum(amount) from public.payment_transactions),
          'allocated',(select sum(amount) from public.payment_allocations),
          'cards',(select count(*) from app_private.class_card_tokens),
          'active',(select count(*) from app_private.class_card_tokens where lifecycle_status='ACTIVE'),
          'issued',(select count(*) from public.audit_events where action='ISSUE_CLASS_CARD'),
          'replaced',(select count(*) from public.audit_events where action='REPLACE_CLASS_CARD'),
          'revoked',(select count(*) from public.audit_events where action='REVOKE_CLASS_CARD'),
          'payments',(select count(*) from public.audit_events where action='RECORD_CASH_PAYMENT'),
          'audits',(select count(*) from public.audit_events));
        """))
        check(totals == {"headers": 2, "allocations": 2, "cash": 10200,
                         "allocated": 10200, "cards": 3, "active": 1,
                         "issued": 2, "replaced": 1, "revoked": 1,
                         "payments": 2, "audits": 7}, "Card concurrency reconciliation failed")
        print("PASS: card and financial reconciliation", flush=True)
    finally:
        for process in PROCESSES:
            if process.poll() is None:
                process.kill()
                process.communicate(timeout=5)
        query("drop database card03_ci with (force);", "postgres")
    check(query("select count(*) from app_private.class_card_tokens;", "cls02_ci") == "0",
          "Baseline card records modified")
    check(query("select count(*) from public.payment_transactions;", "cls02_ci") == "0",
          "Baseline payment records modified")


if __name__ == "__main__":
    main()
