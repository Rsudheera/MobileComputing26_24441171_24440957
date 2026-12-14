# PAY-02.4 — Outstanding fee query API

Deployed to development. Read-only projection of generated immutable fee obligations, before PAY-03 payment allocation. No payments, receipts, obligation generation, financial mutations or balance adjustments.

## API

POST /rest/v1/rpc/list_fee_obligations using publishable key and authenticated JWT. PAYMENT_RECORD (including owner) and a valid live session are required; the same institute lock and actor authorization helper used by preceding payment APIs validates access. The public function is SECURITY INVOKER; the private definer projects only scoped rows. No broader student, class, audit or obligation table permissions are granted.

Example request:

```json
{"target_institute_id":"<uuid>","from_month":"2026-12-01","to_month_exclusive":"2027-01-01","target_student_id":null,"target_class_id":null,"fee_filter":"ALL","page_size":50}
```

Required month bounds use YYYY-MM-01, start inclusive/end exclusive, maximum 12 months. Optional student and class filters may be combined; foreign or missing IDs are rejected. Filters: ALL, OUTSTANDING (positive obligation amount), OVERDUE (positive amount with due date before current institute-local date), DUE_TODAY, UPCOMING, ZERO_FEE. Zero-fee obligations are not overdue or payable. Page size 1–100, default 50.

Result: as_of_date, from_month, to_month_exclusive, currency LKR, balance_basis GENERATED_OBLIGATIONS_ONLY, payments_supported false, filter, summary, items, has_more, next_cursor. Summary covers every row matching the requested filters before pagination: obligation_count, outstanding_count, overdue_count, due_today_count, upcoming_count, zero_fee_count, outstanding_total, overdue_total, due_today_total, upcoming_total. Items contain obligation ID, student and class IDs/codes/current display names, billing period, due date, amount, base amount, rate, currency, scheduled/eligible day counts, policy and fee setting references, creation time, outstanding_amount and due_status. No contact data. Archived students/classes are included for existing obligations. Display names are current rather than historical snapshots.

For next page pass both next_cursor.after_due_date and next_cursor.after_id with the same scope and filters; sort is ascending due_date then UUID. Reset cursor when filters change. Each page is a current snapshot, not a cross-request frozen result. Refresh after new issuance or local midnight. Empty results return zero totals and no cursor. Totals are calculated within the same statement as the page. No client-submitted as-of date.

## Important semantic boundary

Outstanding amounts equal generated obligation amounts because the payment ledger does not yet exist. Do not use this response to infer paid/settled status, authorize card issuance or represent a final receivable ledger. Students without generated obligations are absent; this is not a projection of unissued fees. The UI must label the current results as generated fees only until PAY-03 integrates actual allocations. PAY-03 must replace the provisional balance calculation before payment collection is released, and preserve the zero-fee distinction. No historical as-of settlement reporting.

## Testing and rollout

Rollback-only SQL tests cover owner and delegated staff, separate tenants, revocation, foreign IDs, all due status categories, summary totals, filtering, empty results, tied-date pagination, invalid limits/cursors and anonymous grants. Synthetic trusted inserts test query projections, not generation. Pre-merge and post-merge CI passed; hosted JWT/Postman and performance testing not yet run. Review before deploying to development and reconcile the actual migration version. No production change. Next PAY-02.5 integrated Postman acceptance and then PAY-03 allocation.

## Verified development deployment — 2026-12-14

PR #48 merged at 88111f83e626b48e87f7e02daec040c50395b082. Post-merge SQL regression 49214075851 and repository checks 49214075848 succeeded. Applied the exact tested blob 85c945b909641a5cd284bdcae2d17cc77471d57b as 20261214044528_pay_02_outstanding_fees; filename reconciled without SQL changes. Verified authenticated execute, public invoker mode, no anonymous execute, and unchanged counts (0 fee obligations, 12 enrolments, 270 audit events) across deployment. Security advisor findings unchanged. No production deployment or financial writes.

## PAY-03.5 successor contract

Once PAY-03.5 is deployed, this historical PAY-02.4 provisional calculation is replaced by [allocation-derived balances](ledger-balances.md). Use that document for current response fields and status semantics; the public RPC arguments remain unchanged.
