# PAY-03.5 — Actual outstanding balances

Deployed to development. Replaces the provisional PAY-02.4 projection in list_fee_obligations with current, allocation-derived settlement. Public RPC signature, tenant authorization, range bounds, existing filters and cursor shape are preserved; response semantics change deliberately. No financial records are changed by the migration.

## Contract

POST /rest/v1/rpc/list_fee_obligations with user JWT and publishable key. Requires live PAYMENT_RECORD permission. Required target_institute_id, from_month, to_month_exclusive; optional student/class, fee_filter, page_size and paired cursor fields as documented in [PAY-02.4](outstanding-fees.md). Range is at most 12 months; page size 1–100. Use both next_cursor fields with unchanged scope. Reset cursor after a payment or filter change.

balance_basis is now PAYMENT_ALLOCATIONS; payments_supported is true (ledger calculations enabled, not a release authorization). Each obligation row retains immutable amount, adds paid_amount, outstanding_amount = amount - paid_amount, settlement_status, payment_transaction_id and paid_at. Paid time is the recorded collection timestamp. A positive obligation with a unique allocation is PAID; positive without allocation is UNPAID; zero-value is ZERO_FEE with no payment. PAID and ZERO_FEE are not overdue. due_status for unpaid remains OVERDUE, DUE_TODAY or UPCOMING, based on institute local date; for paid or zero it is PAID or ZERO_FEE. No partial allocation or payment inferred from current enrolment/attendance/fee policy. Archive retains financial history. No client-provided amount or mutable status table.

| Filter | Matches |
|---|---|
| ALL | Every generated obligation in scope |
| OUTSTANDING / UNPAID | Positive obligation without a settlement allocation |
| PAID | Positive obligation with a full allocation |
| OVERDUE / DUE_TODAY / UPCOMING | Unpaid, by local due-date status |
| ZERO_FEE | Zero-value obligation, no cash payment |

Summary counts and totals cover all matched rows before pagination, including generated_total, paid_total, outstanding_total, paid_count, outstanding_count, overdue_count, due_today_count, upcoming_count and zero_fee_count, with existing due totals. generated_total = paid_total + outstanding_total. For institute dashboard totals use ALL plus period/student/class scope, not a single status filter. Totals describe obligations for the selected billing periods, not cash actually collected during that date range. Payment history/reporting by collection time is separate. Current balance as of query, not reconstructed historical balances. Each request is a fresh snapshot, not frozen across pages. No generated obligation is not proof of zero amount owed.

## Example

Before: 7200 generated, 0 paid, 7200 outstanding. Record 4000 against two full obligations; after commit: 7200 generated, 4000 paid, 3200 outstanding. A rejected payment or same-intent replay cannot change the totals again. If all unpaid obligations are settled, outstanding is zero; zero-fee rows stay distinct from paid cash rows. These example amounts are CI fixtures, not actual hosted transactions.

## Frontend and rollout

Check balance_basis before presenting payment statuses; accept new PAID due_status and settlement_status values, avoid assuming every positive amount is outstanding. Display immutable amount, amount paid and remainder separately. Only UNPAID positive rows can be selected for cash. Refresh after confirmed payment and reset pagination; use preview_cash_payment and record_cash_payment for authoritative validation. No offline optimistic ledger update. Receipt/history API in PAY-03.6, hosted acceptance PAY-03.7 and final handoff PAY-03.8. Do not release real collection before acceptance and PAY-04 concurrency/retry gates.

Regression exercises the actual cash writer in isolated SQL: initial and post-payment summaries, overdue removal, paid/unpaid/zero filters, multi-period settlement, replay and rejected amount, tenant/student/class isolation, owner/staff/revoked permissions, same-date pagination and immutable obligations/audit totals. Earlier PAY-02.4 baseline tests intentionally run before replacing the query. Pre-merge and post-merge CI passed; hosted JWT/Postman and concurrent stress pending. No production changes, no direct hosted payment writes.

## Verified development deployment — 2026-12-14

PR #55 merged at ca747e9d70fdbfd11198666ffb14fe3938e1848b. Pre-merge and post-merge SQL/repository CI passed (post-merge 49222283995 / 49222284022). Applied exact tested blob 357583daca031d90f0a301b9b0962f673838a878 as 20261214055144_pay_03_ledger_balances; filename reconciled unchanged. Verified ledger-based function definition, authenticated execute and no anonymous execute. Zero transactions and allocations; two unchanged synthetic obligations and 297 unchanged audits. Security advisor findings unchanged: 20 authenticated GraphQL discoverable tables, private registration no-policy info and leaked-password protection disabled. No cash recording or production changes during deployment.
