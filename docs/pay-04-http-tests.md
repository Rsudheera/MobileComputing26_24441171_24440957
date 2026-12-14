# PAY-04.5 — Hosted interrupted payment recovery acceptance

Collection: [pay-04-payment-recovery.postman_collection.json](../supabase/tests/postman/pay-04-payment-recovery.postman_collection.json). 32 ordered requests, one iteration, development only. The PAY-04.4 migration is deployed as 20261214072226_pay_04_payment_recovery. Collection JSON and embedded JavaScript syntax checked; hosted HTTP acceptance reported passed on 2026-12-14.

## Environment and safety

Reuse the PAY-03.7 development environment and its three dedicated test accounts: baseUrl (https://gbyvposqacszorbagsuy.supabase.co), publishableKey, ownerAEmail, ownerAPassword, ownerBEmail, ownerBPassword, staffEmail, staffPassword, ownerAInstituteId, ownerBInstituteId. Add payRecoveryDeploymentConfirmed=YES. The earlier fixture-creation opt-ins are not required because no fixtures are created.

The collection checks the exact development URL, distinct synthetic institute IDs, synthetic institute name markers, active membership roles and distinct user accounts. It reads the current staff payment permission without changing it. The existing development ledger was independently inspected: the three PAY-03.7 transactions were all collected by owner A, reference Synthetic PAY-03.7, amounts 1200, 2000 and 3200, one with two allocations, all belonging to archived PAY3 students. The collection requires exactly these three owner-collected synthetic headers totaling LKR 6400 and verifies archived student codes, synthetic class codes and four allocations before recovery. If the fixture set or original collector differs, it stops; do not create additional payments or bypass preflight to force acceptance. No fixed dates or future session setup needed. Credentials stay in local Postman environment. Original request keys and transaction IDs are fetched at runtime; no actual fixture IDs or tokens are embedded in the repository.

## Test flow

1. Authenticate owner A, owner B and staff; verify synthetic institutes and memberships.
2. Read existing headers through owner-scoped RLS and retrieve each receipt. Confirm two archived synthetic students, four allocations and one multi-obligation payment.
3. Recover single and multi-obligation committed intents using the original collector, key and exact payload. Check original transaction/receipt/allocations, and reversed selection order plus trimmed reference normalization.
4. Check a new unused key returns NOT_FOUND twice even if the selected obligations are settled; this is read-only and does not imply permission to collect cash again.
5. Reject modified amount, reference, selection and student for a committed key; reject duplicate IDs and null key.
6. Verify foreign owner, non-original staff collector (or restricted staff), anonymous and invalid JWT denials.
7. Compare all three fixture headers and receipts with the pre-test snapshots.

All payment requests are GETs or calls to read-only get_payment_details and recover_cash_payment. Login creates ordinary auth sessions. No calls to record_cash_payment, no fixture creation, no fee generation, no payment or allocation updates, no business permission mutation, no destructive cleanup. New test cash expected: LKR 0. Existing ledger totals expected unchanged (3 transactions, 4 allocations, LKR 6400, 6 obligations including 2 earlier PAY-02 fixtures). The collection's before/after comparison is scoped to the known PAY-03.7 records; final independent development SQL verification will check full ledger and audits. Do not run concurrent fixture creation or alter the archived fixtures while executing.

## Execution and remaining gates

Run all 32 requests in order using Collection Runner, one iteration. Save the request/assertion results and any errors; do not export credentials, tokens or sensitive payloads. If a check fails, stop and inspect the response; there is no payment cleanup to perform. PAY-04.6 records the user-reported hosted result and independently verifies migration parity and unchanged ledger/audits. The actual concurrent SQL scenarios (including rollback and auth revocation while blocked) already passed CI through PAY-04.4. This collection tests hosted recovery and authorization, not simultaneous HTTP requests, network packet loss, device persistence or a new financial write. Those device/concurrent HTTP release gates remain separate; offline cash recording is disabled. No production deployment.

## Acceptance record — 2026-12-14

PR #62 merged at bb3c6ddefaa2b91a6c88b1bbd042edd73ef5e592; pre-merge SQL/repository CI 49235072383 / 49235072396 and post-merge 49235560049 / 49235560050 succeeded. The literal dummy bearer token triggered a Postman Vault import warning; PR #63 (head 595d6793e83957d2ed645ba7d29e278cfb0a2a81) replaces it with a deliberately malformed runtime token and preserves all 32 requests. PR #63 pre-merge SQL/repository CI 49236766484 / 49236766548 passed; merge pending at verification. Developer reported all Postman tests passed after receiving the corrected collection. Exact final executed assertion count and Runner export were not supplied, so acceptance is user-reported. Independent read-only inspection confirmed all 29 migration filenames match development Supabase, three headers, four allocations, LKR 6400 recorded and allocated, six obligations, 330 business audit events including three recording events, zero header allocation or recording audit discrepancies. No financial writes during verification. See [PAY-04.6 acceptance and handoff](payment-reliability-handoff.md). Merge #63 before closing PAY-04.
