"""PAY-04: independent PostgreSQL connections, deterministic lock barriers.

Runs only in the GitHub Actions disposable PostgreSQL service. The committed
fixtures live in a clone of cls02_ci; the clone is dropped even on failure.
No network, hosted credentials, third-party Python packages, or real payments.
"""
import json
import os
import re
import subprocess
import time
import uuid
from pathlib import Path

CONTAINER = os.environ.get("PG_CONTAINER", "")
DB = "pay04_ci"
ROOT = Path(__file__).resolve().parents[3]
OWNER = "00000000-0000-0000-0000-000000000001"
OWNER_SESSION = "00000000-0000-0000-0000-000000000002"
PROCESSES = []


def check(condition, message):
    if not condition:
        raise AssertionError(message)


def command(db=DB, name="pay04_monitor"):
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


def start(name, actor, session, institute, student, obligations, key, amount,
          operation='record_cash_payment'):
    check(operation in ("record_cash_payment", "recover_cash_payment"), "Invalid fixture RPC")
    # Claims are CI fixture values, never user credentials. All RPCs execute
    # under authenticated, not the connection's administrative bootstrap role.
    claims = json.dumps({
        "sub": actor, "role": "authenticated", "session_id": session,
        "is_anonymous": False,
    })
    ids = "array[" + ",".join(uid(item) for item in obligations) + "]"
    check(isinstance(amount, int) and amount > 0, "Fixture amount invalid")
    sql = (
        "begin isolation level read committed;\n"
        "set local statement_timeout='30s';\n"
        "set local lock_timeout='20s';\n"
        "set local idle_in_transaction_session_timeout='60s';\n"
        "set local role authenticated;\n"
        f"set local request.jwt.claim.sub={sqlstr(actor)};\n"
        f"set local request.jwt.claims={sqlstr(claims)};\n"
        f"select public.{operation}({uid(institute)},{uid(student)},"
        f"{ids},{uid(key)},{amount},'PAY04 concurrency fixture')::text;\n"
        "select 'PAY04_READY';\n"
    )
    process = subprocess.Popen(
        command(name=name), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
        stderr=subprocess.PIPE, text=True,
    )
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
              f"Expected {state}/{detail}; rc={process.returncode}; {err}")
        return None
    check(process.returncode == 0, f"Payment session failed: {err}")
    rows = [json.loads(line) for line in out.splitlines() if line.startswith("{")]
    check(len(rows) == 1, f"Expected one RPC result, got {out!r}")
    return rows[0]


def wait_for(sql, processes, description):
    deadline = time.monotonic() + 12
    while time.monotonic() < deadline:
        for process in processes:
            if process.poll() is not None:
                out, err = process.communicate(timeout=2)
                raise AssertionError(
                    f"Session exited before {description}: {out} {err}"
                )
        if query(sql) == "t":
            return
        time.sleep(0.08)
    raise AssertionError(f"Timed out waiting for {description}")


def ready(name, process):
    wait_for(
        "select exists(select 1 from pg_stat_activity where datname='pay04_ci' "
        f"and application_name={sqlstr(name)} and state='idle in transaction' "
        "and query like '%PAY04_READY%');", [process], "first RPC to hold locks",
    )


def blocked(first_name, second_name, first, second):
    wait_for(
        "select exists(select 1 from pg_stat_activity w "
        "join pg_stat_activity h on h.pid=any(pg_blocking_pids(w.pid)) "
        f"where w.datname='pay04_ci' and w.application_name={sqlstr(second_name)} "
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
    check(query("select count(*) from public.payment_transactions;", "cls02_ci") == "0",
          "Expected empty disposable baseline ledger")
    query("create database pay04_ci template cls02_ci;", "postgres")
    try:
        fixture = ROOT / "supabase/tests/ci/pay-04-concurrency-fixtures.sql"
        query(fixture.read_text(encoding="utf-8"))
        data = json.loads(query("""
          select jsonb_build_object(
           'ia',(select id from public.institutes where name='Allocation A'),
           'ib',(select id from public.institutes where name='Allocation B'),
           'sa',(select id from public.students where student_code='ALLOC-A'),
           'sa2',(select id from public.students where student_code='ALLOC-A2'),
           'sb',(select id from public.students where student_code='ALLOC-B'),
           'staff',(select id from auth.users where email='alloc-staff@example.invalid'),
           'ss',(select s.id from auth.sessions s join auth.users u on u.id=s.user_id where u.email='alloc-staff@example.invalid'),
           'ownerb',(select id from auth.users where email='alloc-owner-b@example.invalid'),
           'bs',(select s.id from auth.sessions s join auth.users u on u.id=s.user_id where u.email='alloc-owner-b@example.invalid'),
           'obligations',(select jsonb_object_agg(s.student_code||':'||c.class_code||':'||o.period_start::text,o.id)
             from public.fee_obligations o join public.students s on s.id=o.student_id and s.institute_id=o.institute_id
             join public.classes c on c.id=o.class_id and c.institute_id=o.institute_id)
          );
        """))
        def obligation(student, cls, month):
            return data["obligations"][f"ALLOC-{student}:ALLOC-{cls}:2028-{month:02d}-01"]

        oa = obligation("A", "A", 2)
        oa2 = obligation("A", "A2", 2)
        oa3 = obligation("A2", "A", 2)
        ob = obligation("B", "B", 2)
        march, april, may, june = [obligation("A", "A", month) for month in range(3, 7)]

        def owner(ids, request, amount, student=None):
            return (OWNER, OWNER_SESSION, data["ia"], student or data["sa"], ids, request, amount)

        def staff(ids, request, amount, student=None):
            return (data["staff"], data["ss"], data["ia"], student or data["sa"], ids, request, amount)

        def race(label, args_a, args_b, error=None, rollback=False):
            name_a, name_b = "pay04_" + label + "_a", "pay04_" + label + "_b"
            a = start(name_a, *args_a)
            ready(name_a, a)
            b = start(name_b, *args_b)
            # Observe actual lock dependency, not an assumed overlap or sleep.
            blocked(name_a, name_b, a, b)
            release(a, "rollback" if rollback else "commit")
            result_a = finish(a)
            check(result_a["status"] == "CREATED", label + ": first RPC did not create")
            if error is None:
                release(b)
            result_b = finish(b, error)
            print("PASS:", label, flush=True)
            return result_a, result_b

        k = key()
        first_key = k
        a, b = race("identical_key", owner([oa], k, 1200), owner([oa], k, 1200))
        check(b["status"] == "EXISTING" and b["transaction"] == a["transaction"]
              and b["allocations"] == a["allocations"], "Concurrent replay changed payment")

        # Simulate response loss after a real commit: recover from a separate
        # authenticated connection, without recording again.
        reader = start("pay04_recover_committed", *owner([oa], first_key, 1200),
                       operation="recover_cash_payment")
        ready("pay04_recover_committed", reader)
        release(reader)
        recovered = finish(reader)
        check(recovered["status"] == "COMMITTED" and recovered["transaction"] == a["transaction"]
              and recovered["allocations"] == a["allocations"], "Committed recovery changed receipt")
        # Recovery waits behind an in-flight writer, then sees its committed
        # outcome or absence after rollback. The rollback leaves oa2 payable.
        request = key()
        wname = "pay04_recovery_writer"
        rname = "pay04_recovery_reader"
        writer = start(wname, *owner([oa2], request, 2000))
        ready(wname, writer)
        reader = start(rname, *owner([oa2], request, 2000),
                       operation="recover_cash_payment")
        blocked(wname, rname, writer, reader)
        # Roll back the test writer so established fixture totals are unchanged.
        release(writer, "rollback")
        finish(writer)
        release(reader)
        check(finish(reader)["status"] == "NOT_FOUND", "Rolled-back recovery found payment")
        holder = start("pay04_recovery_holder", *owner([oa], first_key, 1200))
        ready("pay04_recovery_holder", holder)
        reader = start("pay04_recovery_waiter", *owner([oa], first_key, 1200),
                       operation="recover_cash_payment")
        blocked("pay04_recovery_holder", "pay04_recovery_waiter", holder, reader)
        release(holder)
        finish(holder)
        release(reader)
        check(finish(reader) == recovered, "Recovery after lock wait changed result")
        print("PASS: independent-session payment recovery", flush=True)

        k = key()
        race("conflicting_key", owner([oa2], k, 2000),
             owner([oa3], k, 2000, data["sa2"]),
             error=("22023", "PAYMENT_REQUEST_CONFLICT"))
        race("overlap", owner([march], key(), 2000),
             staff([march, april], key(), 4000),
             error=("23505", "OBLIGATION_ALREADY_SETTLED"))
        check(query(f"select count(*) from public.payment_allocations where obligation_id={uid(april)};") == "0",
              "Overlap rejection partially settled an obligation")

        k = key()
        a, b = race("rollback_retry", owner([april], k, 2000),
                    owner([april], k, 2000), rollback=True)
        check(b["status"] == "CREATED" and a["transaction"]["id"] != b["transaction"]["id"],
              "Rolled-back request was not recreated")
        check(query(f"select count(*) from public.payment_transactions where id={uid(a['transaction']['id'])};") == "0",
              "Rolled-back header persisted")

        # Independent tenant must commit while the first tenant still holds locks.
        a = start("pay04_independent_a", *owner([may], key(), 2000))
        ready("pay04_independent_a", a)
        b = start("pay04_independent_b", data["ownerb"], data["bs"], data["ib"],
                  data["sb"], [ob], key(), 9000)
        ready("pay04_independent_b", b)
        release(b)
        check(finish(b)["status"] == "CREATED", "Independent tenant payment failed")
        check(a.poll() is None, "First tenant released before independent commit")
        release(a)
        check(finish(a)["status"] == "CREATED", "First tenant payment failed")
        print("PASS: independent_tenants", flush=True)

        def deny_after_wait(label, waiter_args, invalidate_sql, restore_sql):
            # Hold institute A with an existing payment replay (no new financial row).
            # Invalidate the waiting staff's auth state only after observing blocking.
            name_a, name_b = "pay04_" + label + "_a", "pay04_" + label + "_b"
            a = start(name_a, *owner([oa], first_key, 1200))
            ready(name_a, a)
            b = start(name_b, *waiter_args)
            blocked(name_a, name_b, a, b)
            query(invalidate_sql)
            release(a)
            check(finish(a)["status"] == "EXISTING", "Holder replay changed")
            finish(b, ("42501", "Active session required"))
            query(restore_sql)
            print("PASS:", label, flush=True)

        session_id = uid(data["ss"])
        staff_id = uid(data["staff"])
        remove_session = f"delete from auth.sessions where id={session_id};"
        restore_session = f"insert into auth.sessions(id,user_id) values({session_id},{staff_id});"
        candidate = key()
        pending = staff([oa3], candidate, 2000, data["sa2"])
        deny_after_wait("revoked_while_waiting", pending, remove_session, restore_session)
        # Set expiry after the wait begins. now() would still reflect the earlier
        # transaction start; clock_timestamp() must reject the newly expired session.
        deny_after_wait("expired_while_waiting", pending,
                        f"update auth.sessions set not_after=clock_timestamp() where id={session_id};",
                        f"update auth.sessions set not_after=null where id={session_id};")
        deny_after_wait("banned_while_waiting", pending,
                        f"update auth.users set banned_until=clock_timestamp()+interval '1 hour' where id={staff_id};",
                        f"update auth.users set banned_until=null where id={staff_id};")
        check(query(f"select count(*) from public.payment_transactions where idempotency_key={uid(candidate)};") == "0",
              "Denied waiters created payment headers")
        check(query(f"select count(*) from public.payment_allocations where obligation_id={uid(oa3)};") == "0",
              "Denied waiters consumed unpaid obligation")

        a, b = race("disjoint_same_tenant", owner([june], key(), 2000), pending)
        check(b["status"] == "CREATED", "Distinct obligations should settle")
        # A committed receipt cannot be returned to a revoked session either.
        deny_after_wait("revoked_replay_while_waiting", pending, remove_session, restore_session)


        totals = json.loads(query("""
          select jsonb_build_object(
            'headers',(select count(*) from public.payment_transactions),
            'allocations',(select count(*) from public.payment_allocations),
            'cash',(select sum(amount) from public.payment_transactions),
            'allocated',(select sum(amount) from public.payment_allocations),
            'unpaid',(select count(*) from public.fee_obligations o where o.amount>0
                and not exists(select 1 from public.payment_allocations a
                  where a.institute_id=o.institute_id and a.obligation_id=o.id)),
            'audit_mismatches',(select count(*) from public.payment_transactions t
                where (select count(*) from public.audit_events e where e.institute_id=t.institute_id
                    and e.entity_id=t.id and e.action='RECORD_CASH_PAYMENT')<>1),
            'audits',(select count(*) from public.audit_events where action='RECORD_CASH_PAYMENT'),
            'header_mismatches',(select count(*) from public.payment_transactions t
                where t.amount is distinct from (select sum(a.amount) from public.payment_allocations a
                    where a.institute_id=t.institute_id and a.transaction_id=t.id))
          );
        """))
        check(totals == {"headers": 8, "allocations": 8, "cash": 22200, "allocated": 22200,
                         "unpaid": 0, "audit_mismatches": 0, "audits": 8, "header_mismatches": 0},
              f"Concurrency ledger mismatch: {totals}")
        print("PASS: committed ledger and audit reconciliation", totals, flush=True)
        # All committed payments were made after the producer hook migration.
        # Concurrent identical replays and rolled-back/denied requests must not
        # add another event. Fixture intentionally has no designated recipients.
        check(query("select count(*) from app_private.notification_events;") == "8"
              and query("select count(*) from app_private.notification_deliveries;") == "8"
              and query("select count(*) from app_private.notification_deliveries where initial_status='FAILED' and initial_failure_code='RECIPIENT_UNAVAILABLE';") == "8"
              and query("select count(*) from public.payment_transactions t where (select count(*) from app_private.notification_events e where e.institute_id=t.institute_id and e.source_id=t.id and e.event_type='PAYMENT_CONFIRMED')<>1;") == "0"
              and query("select count(*) from app_private.notification_dispatch_attempts;") == "0",
              "Concurrent payment notification capture mismatch")
        print("PASS: one logical intent per committed payment; no duplicate dispatch", flush=True)

    finally:
        for process in PROCESSES:
            if process.poll() is None:
                process.kill()
                process.communicate(timeout=5)
        query("drop database pay04_ci with (force);", "postgres")
    check(query("select count(*) from public.payment_transactions;", "cls02_ci") == "0",
          "Baseline ledger was modified")


if __name__ == "__main__":
    main()
