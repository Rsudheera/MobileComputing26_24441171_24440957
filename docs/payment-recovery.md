# PAY-04.4 — Interrupted online cash payment recovery

Deployed to development. Adds a nonmutating recovery RPC; existing record_cash_payment replay behavior is unchanged. No new request registry, payment status column, client grants to tables, or automatic offline writer.

POST /rest/v1/rpc/recover_cash_payment with the existing user JWT and publishable key. Same payload as record_cash_payment:

```json
{"target_institute_id":"<uuid>","target_student_id":"<uuid>","obligation_ids":["<uuid>"],"request_id":"<original-uuid>","confirmed_amount":1200.00,"payment_reference":null}
```

The authorized original collector must supply the original intent. Uses lock_people_actor(PAYMENT_RECORD), including post-lock session validation. Reads the tenant/request-key index after the institute lock; existing transaction must match original membership, student, sorted distinct obligation IDs, exact amount and normalized reference. Public wrapper is invoker; private implementation is definer with empty search_path and explicit tenant/caller checks. Anonymous execute denied. No new contact fields or lookup by key alone. Normalization follows the existing recording contract (1–50 IDs, positive exact cents, trimmed reference). No mutation of financial data or audit events.

| Result | Meaning and client action |
|---|---|
| COMMITTED | Matching committed transaction and original allocations returned. Use original receipt and refresh balances/history. |
| NOT_FOUND | No committed header for this key visible at the instant of the locked check; transaction null, allocations empty. Does not establish that physical cash was not collected, that the obligation remains payable, or that a delayed original request cannot still arrive. Keep the same intent/key. |
| 22023 PAYMENT_REQUEST_CONFLICT | Key exists but original collector or payload does not match. Stop and reconcile authorized history; never overwrite or generate a replacement key automatically. |
| 42501 | Session or permission invalid. Reauthenticate original collector if authorized; otherwise authorized manual reconciliation through history. |
| Other errors, timeout, transport loss | Outcome remains uncertain. Retain pending intent and retry recovery online. |

## Flutter integration contract

Persist one pending intent BEFORE initial network submission, including institute, student, collector membership, request UUID, sorted obligation UUIDs, exact amount in minor units and normalized reference. Store locally with appropriate protection; do not persist JWTs or passwords in the intent. State transitions: PREPARED -> SUBMITTED -> CONFIRMED on committed response; on transport interruption -> UNKNOWN -> RECOVERING. On COMMITTED retain receipt identity and mark CONFIRMED. On NOT_FOUND keep UNKNOWN; only explicitly reconfirm the original already-collected cash intent and resubmit the identical payload with original UUID to record_cash_payment. Never request cash again merely because of timeout. The writer may return CREATED or EXISTING, both final after successful HTTP commit. A competing payment may settle an obligation; refresh history, reconcile physical cash manually, and do not blindly create a new key. On permission loss or conflict retain protected unresolved intent and require reconciliation. Avoid automatic recording on reconnect, cross-account or cross-tenant replay, and displaying stale results after context changes. This is recovery of an interrupted online submission, not offline cash collection.

## Tests and boundaries

Rollback SQL tests exercise missing key before payment, exact committed recovery, normalized order/reference, mismatched identity/amount/selection, missing key even on a paid obligation, same-key replay, delegated staff, revoked permission, invalid session, foreign tenant, anonymous grants and unchanged payment/audit counts. Independent-session CI tests use disposable cloned database to check recovery of committed receipt in a new connection, waiting behind a writer which rolls back, and waiting behind a replay of a committed payment. Existing concurrency and authorization tests remain. SQL and Python regression execution passed pre-merge and post-merge CI. The sequential SQL test observes its own uncommitted fixture within its transaction; independent-session tests establish actual commit visibility. These are SQL tests with simulated JWT claims, not actual lost HTTP responses. Hosted acceptance and mobile durable intent storage/device recovery still pending. No financial data writes, production changes or offline payment queue in this PR. Review and merge before applying exact candidate migration to development. PAY-04.5 integration testing and PAY-04.6 final verification/handoff follow.

## Verified development deployment — 2026-12-14

PR #61 merged at cc484f7c6c39b78f73cf023d42e5b2e1a366f4dd. Pre-merge SQL/repository CI 49233335177 / 49233335294 and post-merge 49234204759 / 49234204540 all succeeded. Applied exact reviewed blob 1d842a02fd34c32a1ddd4919b9dc77644c17d702 as 20261214072226_pay_04_payment_recovery; filename reconciled unchanged. Public recovery wrapper is invoker, authenticated execute enabled, anonymous execute denied. Three transactions, four allocations, LKR 6400 recorded, six obligations and 330 audit events unchanged. Security advisor findings unchanged: one registration no-policy info, 20 authenticated GraphQL discoverable tables, leaked-password protection disabled. No hosted financial writes or production changes. See [PAY-04.5 acceptance](pay-04-http-tests.md).
