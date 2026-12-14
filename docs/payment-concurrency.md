# PAY-04.1 / PAY-04.2 — Payment idempotency review and concurrent regression

## Baseline review (PAY-04.1)

PAY-03 formal handoff PR #58 merged at 449c0a3d7fc918503dc5037b369f0ceb8bcf2cdf. Both pre-merge CI jobs 49225877887/49225877895 and post-merge jobs 49226966776/49226966787 succeeded. The PAY-03 hosted sequential acceptance is recorded in payment-frontend-handoff.md.

Reviewed develop migrations 20261214051221, 20261214052913, 20261214053614, 20261214054447, 20261214055144, and the authorization helper in 20261212072635 and staff management in 20261204165734.

| Mechanism | Finding |
|---|---|
| Request identity | Unique (institute_id,idempotency_key); same collector, normalized reference, student, sorted obligation IDs and amount must match on replay |
| Double settlement | Unique (institute_id,obligation_id) allocation; full positive immutable obligation amount required |
| Serialization | lock_people_actor locks institute then active membership; payment triggers acquire institute lock again in same transaction; staff-management writes also lock institute first |
| Atomicity | Header, allocations and recording audit are inserted in one transaction; deferred allocation-total checks run at commit |
| Replay | Matching committed request returns EXISTING with original immutable transaction and allocations; mismatches fail with PAYMENT_REQUEST_CONFLICT |
| Tenant isolation | Composite tenant/student FKs, scoped queries, existing RLS, authenticated RPC with explicit PAYMENT_RECORD check |

Do not add another request registry, duplicate uniqueness constraint or global lock without evidence. At default READ COMMITTED, separate volatile statements after acquiring the institute lock are expected to see a competing transaction's committed ledger. This expectation needs actual concurrent regression rather than an assumed result. Stronger transaction isolation may produce serialization or uniqueness failures instead; it is not tested here. Institute-wide serialization is intentionally conservative, not a throughput benchmark.

Review finding for PAY-04.3: the helper checks the auth session and user status before waiting on the institute lock, then rechecks membership/permission after locking. It does not explicitly repeat the session/user validity check after the wait. Test and harden this timing window and use a fresh wall-clock expiry check where required. This is a source-review finding, not a demonstrated hosted exploit. Review lock timeout and transient error handling; do not weaken authorization for replay.

## Concurrent regression (PAY-04.2)

The Python standard-library runner supabase/tests/ci/pay-04-concurrency.py executes against the actual migrated SQL functions using independent PostgreSQL connections in the GitHub Actions service. After the existing rollback suite and its postconditions, it clones cls02_ci into pay04_ci, creates synthetic committed fixtures there, exercises real commit/rollback and drops the clone in finally. It requires GITHUB_ACTIONS=true and a Docker service container ID; it is not a hosted test. Each actor uses authenticated with simulated JWT claims; no hosted credentials. Each contention case waits for the first payment RPC to finish inside an open transaction and observes the second connection blocked by the first using pg_stat_activity/pg_blocking_pids before releasing the first; no fixed sleep used to assume contention.

| Case | Expected outcome |
|---|---|
| Same actor/key/payload | One CREATED, one EXISTING; same transaction, receipt and allocations |
| Same key, conflicting payload | First commits, second PAYMENT_REQUEST_CONFLICT |
| Different keys, overlapping obligations, owner/staff | First commits; second OBLIGATION_ALREADY_SETTLED; no partial settlement of its other item |
| First transaction rolls back, same key retry waits | Second creates; first header absent |
| Different institutes | Second commits while first institute transaction remains open |
| Same institute, different obligations | Both commit after serialization |
| Final reconciliation | 8 headers, 8 allocations, LKR 22200 cash and allocated, no unpaid positive fixture or audit/total mismatch |

The fixture contains eight positive obligations plus one zero-fee obligation; only the positive obligations are settled. These are ephemeral SQL fixtures, not real cash. All cases run in one disposable clone; the original baseline remains unchanged. A bounded wait and statement/lock timeout make unexpected contention fail the job rather than hang. The script is wired after existing postconditions; Python compilation and actual execution occur in CI. PR #59 merged at 6a2474f15e02bfe5a4168cb84689878db29516e9. Pre-merge SQL/repository CI 49227661032 / 49227660938 and post-merge 49227946219 / 49227946237 all succeeded.

## Next gates

After successful CI, PAY-04.3 addresses demonstrated retry/authorization gaps and post-wait session checks; PAY-04.4 defines safe ambiguous-outcome recovery for the mobile app, including persisted intent UUID and exact payload, same actor/session reauthorization, no blind new key, and reconciliation via receipt/history. PAY-04.5/04.6 integration verification and handoff follow. Hosted concurrent HTTP, scale testing, device acceptance, offline writes and production release remain pending. Existing PAY-03 security advisor findings remain open. No hosted migration, financial write or external tracker change in this PR.

## PAY-04.3 successor — post-lock authorization

The [authorization hardening](payment-post-lock-authorization.md) candidate addresses the session timing review finding and extends the independent-session regression suite. Existing request/obligation uniqueness and institute locking remain unchanged. New tests await CI.
