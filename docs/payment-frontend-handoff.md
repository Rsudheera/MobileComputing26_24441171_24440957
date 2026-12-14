# PAY-03.8 — Payment management acceptance and frontend handoff

## Development acceptance — 2026-12-14

Core PAY-03.1–03.6 deployed to development. PR #57 merged at 229b0b65a87d4060cbcb27efa10aa03fd41b9879. Pre-merge SQL/repository CI 49223905995 / 49223906030 and post-merge 49225412641 / 49225412717 all succeeded. Developer reported all Postman tests passed (81-request collection; exact executed assertion count and Runner export not supplied). Independent read-only inspection found all 27 repository migration filenames match the hosted history.

| Migration | Hosted version |
|---|---|
| Cash transaction headers | 20261214051221 |
| Full-settlement allocations | 20261214052913 |
| Cash recording API | 20261214053614 |
| Settlement validation | 20261214054447 |
| Ledger balances | 20261214055144 |
| History and receipt references | 20261214055851 |

| Verification | Result |
|---|---|
| PAY3 obligations | 4, belonging to 2 students and 2 classes, all archived |
| Cash headers | 3 |
| Allocations | 4 |
| Multi-obligation headers | 1 |
| Generated, collected and allocated | LKR 6400 each |
| Unsettled amount on PAY3 fixtures | LKR 0 |
| Header/obligation allocation mismatches | 0 |
| Missing or duplicate payment recording audits | 0 |
| Entire development ledger | 6 obligations, 3 headers, 4 allocations |

The two earlier PAY-02 obligations remain separate. The new synthetic ledger rows and audits must remain immutable. No financial writes or production deployment during verification. RLS enabled on fee_obligations, payment_transactions and payment_allocations; anonymous SELECT denied; authenticated direct INSERT/UPDATE/DELETE denied. All five payment/ledger public RPCs are invoker wrappers with authenticated execute and no anonymous execute. Existing security advisor findings remain: one private registration RLS no-policy informational finding, 20 authenticated GraphQL discoverable tables (not evidence of unauthorized row access), leaked-password protection disabled. Current hosted changelog could not be independently checked using web search; this verification uses actual repository and database state.

## Frontend integration contract — Ruwan

Implement typed repository calls in the existing institute-scoped Flutter architecture. Use the user JWT and publishable key; never use a service key. Owner and authorized PAYMENT_RECORD staff can collect and read payments. Owner-only policy and fee issuance stay separate. Gate collection in the app until PAY-04 concurrency/retry acceptance; UI development and synthetic tests may proceed. All financial writes online only for this slice. Clear scoped state on logout/tenant switch, discard late responses, and avoid logging sensitive payloads.

| Screen or operation | RPC | Contract |
|---|---|---|
| Outstanding fees | list_fee_obligations | [Ledger balances](ledger-balances.md): PAYMENT_ALLOCATIONS; PAID/UNPAID/ZERO_FEE; paid/outstanding amounts; period, student/class and cursor |
| Cash confirmation | preview_cash_payment | [Settlement validation](cash-settlement-validation.md): one student, 1–50 positive unpaid obligations; nonbinding total and items |
| Record cash | record_cash_payment | [Cash API](cash-payment-api.md): student, selected IDs, stable request UUID, exact confirmed amount, optional reference; CREATED or EXISTING |
| History | list_payment_transactions | [History](payment-history.md): collection date range (366 days maximum), student/collector, cursor and collected total |
| Receipt details | get_payment_details | [Receipt lookup](payment-history.md): exactly one transaction ID or receipt number; itemized immutable amounts, current directory names |

### Suggested implementation order

1. Upgrade the fee list from provisional generated fees to ledger-based balances. Treat zero-fee as distinct from a cash payment. Use ALL for aggregate totals, keep billing-month balances separate from actual collection-date totals. Only select positive UNPAID rows of one student. Preserve exact decimals using integer cents or a decimal-safe representation. Do not compute a separate authoritative amount.
2. Preview selection, display itemized server total, confirm cash received (after any change), optionally capture a reference. Persist the intent UUID with the exact normalized payload before submission, scoped to institute, student and collector. Disable duplicate taps. Do not store credentials in the intent. No new UUID after a timeout. Same collector with valid session may replay the exact intent; reconcile ambiguous outcomes using authorized history. Never replay a changed payload or another collector's key. Do not show success until HTTP commit is confirmed. No automatic offline financial queue.
3. Handle 42501 permission/session errors, 22023 INVALID_PAYMENT_SELECTION / INVALID_CASH_AMOUNT / PAYMENT_AMOUNT_MISMATCH by refreshing and reconfirming, 22023 PAYMENT_REQUEST_CONFLICT by reconciling original intent, 23505 OBLIGATION_ALREADY_SETTLED by refreshing history and balances, and 23514 PAYMENT_ALLOCATION_TOTAL_MISMATCH as a failed commit. Distinguish unknown network outcome from known failure; don't automatically collect cash again. Refresh outstanding data and reset pagination after confirmed settlement.
4. History screen: local date range, optional student/collector filters, summary across full filtered range, cursor and loading/empty/error handling. Receipt details display immutable amounts, receipt number, collection timestamp, allocation class/period and current student/class names. No public receipt sharing or PDF generation yet; receipt rendering and delivery are PAY-05 work.
5. Add repository decoding, authorization/state, pagination, amount mismatch, multi-obligation payment, duplicate tap and uncertain outcome widget tests. Run flutter analyze and flutter test; device acceptance with isolated synthetic data. No actual collection until remaining release gates pass.

## PAY-04 next proposed work

The present cash writer already uses per-institute request uniqueness, full-allocation uniqueness and institute-level lock serialization, and returns same-intent replay. Sequential retry is verified by SQL and reported HTTP acceptance. PAY-04 must explicitly verify concurrent requests from independent sessions, same-key identical vs conflicting payloads, different keys for overlapping obligations, transaction rollback/retry and uncertain response recovery. Use a disposable CI database and separate connections for concurrency tests; avoid creating additional hosted financial records unless explicitly authorized. Review lock ordering, isolation and timeout behavior before adding changes; don't duplicate already implemented constraints. Frontend persistence/reconciliation tests are separate integration gates. Offline financial writes remain disabled pending sync policy. No receipt delivery, card activation, adjustments, refunds, grace-policy enforcement or production readiness claim. Existing fee-version/late-join limitations from PAY-02 remain. SRS and external tracker unchanged.

## Closure

PAY-03.7 acceptance reported passed and financial integrity independently verified; PAY-03.8 verification and handoff authored, pending merge of this documentation-only PR. Close the planned core backend PAY-03 slice after merge, then proceed to PAY-04. No additional Supabase migration required.

## PAY-05.3 successor handoff

The deployed payment capture and receipt document endpoints, current acceptance results and full Flutter implementation sequence are in [PAY-05.3 closure and Flutter handoff](payment-receipt-frontend-handoff.md). Use that current status rather than the earlier provisional release notes above.
