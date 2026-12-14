# PAY-03.7 — Cash payment HTTP acceptance

Collection: [pay-03-payment-management.postman_collection.json](../supabase/tests/postman/pay-03-payment-management.postman_collection.json). 81 ordered requests, one iteration, development only. PAY-03.1–03.6 reviewed migrations are deployed. Script syntax and JSON structure checked; hosted HTTP acceptance passed as reported by the developer on 2026-12-14.

## Environment

Reuse dedicated synthetic PAY-02.5 Postman accounts and environment. Keep credentials in local environment only.

| Variable | Value |
|---|---|
| baseUrl | https://gbyvposqacszorbagsuy.supabase.co |
| publishableKey | Development publishable API key |
| ownerAEmail, ownerAPassword | Synthetic institute A owner login |
| ownerBEmail, ownerBPassword | Synthetic institute B owner login |
| staffEmail, staffPassword | Synthetic institute A admin staff login |
| ownerAInstituteId, ownerBInstituteId | Distinct synthetic institute UUIDs |
| allowFixtureCreation | YES |
| payDeploymentConfirmed | YES |
| payImmutableFixturesAccepted | YES |
| payCashFixturesAccepted | YES |

The last variable explicitly acknowledges permanent synthetic cash transactions. The preflight uses the same verified synthetic institute/account markers as PAY-02.5, exact development URL and Asia/Colombo timezone. Use full collection in sequence, one iteration, no parallel requests. At least two future local calendar dates must remain this month; do not cross midnight. Do not run on production. Do not perform other payment writes in synthetic institute A during the run, since daily collection totals are checked against a baseline. Existing synthetic PAY-02.5 obligations are untouched.

## Test flow

Creates two unique PAY3-prefixed classes (LKR 2000 and 1200 base fees), two synthetic students, four future sessions and four enrolments. Both students cover both dates in each class. Previews and issues four positive current-month obligations; expected amounts come from the server quote (the applicable inherited policy may affect amounts). If a preview yields a zero amount, the run stops before issuing any obligations. No institute-wide policy mutation. The owner records two individual full payments for student 1, testing incorrect confirmed amounts, cross-tenant denial, mixed paid/unpaid rejection, same-intent replay and conflicting key rejection. Student 2 receives one transaction containing two full allocations. If the staff account has PAYMENT_RECORD, staff records it and replays it; otherwise staff is denied and the owner records it. No permission changes.

Verifies ledger-derived paid/unpaid balances, transaction history, pagination, local daily total delta, collector filter, receipt retrieval by ID and number, itemized multi-obligation receipt, unauthorized and anonymous denial, and history after archival. Normal successful cleanup withdraws four synthetic enrolments, cancels four sessions and archives both classes and students.

## Permanent financial data warning

A successful run creates **four permanent fee obligations, three immutable payment transactions and four allocations**, plus audit history. With the usual system default, the total synthetic cash is LKR 6400. These are test ledger entries, not real cash. They remain in the development database even after archival and are included in financial totals when synthetic records are in scope. Do not delete or change them manually. The runner stops on failed assertions; inspect its results and the unique fixture prefix before rerunning. A new run creates more permanent test financial data. Do not rerun only to obtain an assertion count.

## Acceptance

Import the collection, select the dedicated development environment and set explicit opt-ins. Run all 81 requests with one iteration. Record request/assertion counts, fixture prefix, transaction/receipt references and any failed requests. CI runs isolated rollback-only SQL tests, not this hosted collection. The collection covers sequential retry behavior; simultaneous requests and offline recovery remain PAY-04 work. After successful hosted testing, PAY-03.8 verifies migration parity, ledger totals, allocations, audit counts and permissions, and records the frontend handoff. Do not enable production collection before subsequent security and concurrency gates.

## Acceptance record — 2026-12-14

Developer reported all Postman tests passed after merging PR #57 (229b0b65a87d4060cbcb27efa10aa03fd41b9879). The collection contains 81 ordered requests; executed assertion count and exported Runner report were not provided, so HTTP acceptance is user-reported rather than independently replayed. Both pre- and post-merge CI checks passed (post-merge SQL 49225412641 and repository 49225412717). Independent read-only verification confirmed all 27 migration filenames match the development history, 4 PAY3 obligations on 2 archived students and 2 archived classes, 3 payment headers, 4 allocations, exactly one two-allocation transaction, LKR 6400 generated/collected/allocated, zero allocation mismatches and one recording audit per transaction. Total development ledger: 6 obligations (including 2 prior PAY-02 fixtures), 3 transactions, 4 allocations. No test rerun or new financial writes during verification. See [PAY-03 closure and frontend handoff](payment-frontend-handoff.md).
