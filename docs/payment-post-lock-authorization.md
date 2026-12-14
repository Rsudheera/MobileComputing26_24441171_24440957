# PAY-04.3 — Post-lock authorization hardening

Candidate migration: 20261214064000_pay_04_post_lock_authorization.sql. Deployed to development. PR #59 concurrent database regression passed pre- and post-merge CI; no additional uniqueness or locking mechanism is needed based on those tests.

## Finding and fix

The shared private lock_people_actor helper previously checked the caller's session and auth user before locking the active institute and membership. It rechecked permission after locking but did not explicitly recheck auth session/user state. A wait for another payment could therefore outlast a revocation, expiry or account ban.

The candidate preserves the existing function signature, SECURITY INVOKER mode, empty search_path, revoked direct client EXECUTE, institute-then-membership lock order and permission checks. It rechecks the same session/user ownership, session not_after, email confirmation, anonymous status and ban after the locks and permission check; both time checks now use clock_timestamp() instead of transaction-start now(). SQLSTATE 42501 with Active session required continues to be the rejection for invalid auth state. No public API, payment payload, table, ledger, grant or allocation changes.

This deliberately hardens the existing shared helper rather than introducing another parallel authorization implementation. Other current callers (people, enrolments and fee APIs) benefit as well. Their relevant existing rollback tests run again after applying the candidate. Existing staff-management and other independent auth paths are not changed.

## Concurrency tests

The disposable pay04_ci database clone retains the six existing race scenarios. Four new tests hold institute A with a committed payment replay, start a delegated staff payment or replay in a second independent session, observe actual blocking, then change the waiting staff's auth state in a third administrative fixture connection before releasing the lock.

- Delete the waiting staff's session: deny new payment.
- Expire the waiting staff's session after its transaction starts: deny new payment using wall-clock time.
- Ban the waiting staff's auth account: deny new payment.
- Revoke the waiting staff's session during a replay of a previously committed payment: deny receipt replay.

Restore fixture auth state between cases. Assert rejected requests leave no header or allocation, that the same request UUID may later succeed when the valid session is restored, and that final reconciliation is unchanged (8 payments, 8 allocations, LKR 22200, no audit/amount mismatches). No hosted financial writes. New tests passed pre-merge and post-merge CI. Test JWT claims are simulated, not signature or hosted gateway acceptance.

## Boundaries

This narrows the authorization timing window at READ COMMITTED, not an absolute guarantee of instant revocation during every instruction after the final check. It does not lock auth rows, change Supabase JWT expiration or auth settings, alter transaction isolation, or retry financial writes automatically. Higher-isolation behavior, hosted concurrent HTTP, load testing and device tests are not claimed. Existing security advisor findings remain to be addressed separately. Current Supabase changelog was unavailable via web; relevant connected Supabase documentation search was consulted.

PAY-04.4 will implement interrupted-payment reconciliation (stable persisted request identity, safe exact replay, history/receipt reconciliation and no blind new request ID). Offline cash recording remains disabled. Review and merge this migration after CI, then deploy the exact reviewed SQL to development and reconcile its actual migration version. No production changes or external tracker/SRS changes.

## Verified development deployment — 2026-12-14

PR #60 merged at 6a3d26fff0e4ca281cbfe1bcdd64a18da12eedd0. Pre-merge SQL/repository CI 49228456428 / 49228456501 and post-merge 49232657272 / 49232657271 all succeeded. Exact reviewed blob 43c99af2f01822e566f7fcb0ef1e73008b7c33dc applied as 20261214071016_pay_04_post_lock_authorization; filename reconciled unchanged. Verified post-lock check present and no direct authenticated/anonymous execute on shared helper. Three transactions, four allocations, LKR 6400 recorded, six obligations and 330 audit events unchanged. Existing security advisor findings unchanged (one private registration no-policy info, 20 authenticated GraphQL discoverable tables, leaked-password protection disabled). No financial writes or production changes.
