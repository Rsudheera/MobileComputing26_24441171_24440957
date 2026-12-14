# PAY-03.6 — Payment history and receipt references

Deployed to development. Two read-only RPCs for authorized institute owners and delegated PAYMENT_RECORD staff. Live session and tenant checks use the established lock_people_actor helper. Public wrappers are SECURITY INVOKER; privileged query helpers live in app_private with explicit tenant scope. No additional direct table grants, payment writes, notifications, or receipt files.

## Transaction history

POST /rest/v1/rpc/list_payment_transactions, using user JWT and publishable key.

```json
{"target_institute_id":"<uuid>","from_date":"2026-12-01","to_date_exclusive":"2027-01-01","target_student_id":null,"target_collector_membership_id":null,"page_size":50}
```

Required bounds are date-only strings, inclusive start/exclusive end in the institute timezone, up to 366 days (2000-01-01 to 2100-01-01 exclusive supported boundary). Optional student and collector membership IDs must belong to the selected institute. Archived students and inactive historical collectors remain eligible for history. Sort collection timestamp descending then transaction UUID ascending. Page size default 50, maximum 100. Pass both next_cursor.after_collected_at and next_cursor.after_id unchanged with the same scope for the next page; reset after changes. No frozen multi-request snapshot. Response includes from_date, to_date_exclusive, timezone, currency, summary(transaction_count, collected_total), items, has_more and next_cursor. Totals cover the entire filtered set, not just the page. Each header is counted once regardless of allocation count.

Items contain transaction ID, student ID/code/current name, collector membership ID, receipt number, amount, currency, cash method, optional external reference, collection and recording timestamps, and allocation_count. No contact details, auth user metadata or idempotency key in these projections. The existing direct table read grants are unchanged. Collection-date totals represent cash received during the specified range, unlike billing-period balances from list_fee_obligations.

## Itemized receipt lookup

POST /rest/v1/rpc/get_payment_details:

```json
{"target_institute_id":"<uuid>","target_transaction_id":"<uuid>"}
```

Or pass target_receipt_number instead of target_transaction_id (exactly one). Receipt number format RCPT- followed by 32 hexadecimal characters; trim surrounding whitespace and normalize case. No prefix/substring search. Lookup outside the tenant returns the same PAYMENT_NOT_FOUND detail as an unknown transaction (22023); authorization failure 42501. Results contain transaction (without request key), student (ID/code/current name/active), allocations (allocation and obligation IDs, class ID/code/current name, billing period, due date, allocated amount, currency) and timezone. Allocations sort by period, class and obligation ID. Monetary values, collection timestamp, identifiers and receipt number are immutable ledger fields; student/class display names are current directory values, not historical receipt snapshots. Collector membership ID is retained; no collector contact data or additional identity-directory permission. Receipt number is a lookup reference, not a generated PDF, printer output, or public receipt link.

## Integration and tests

Use current tenant/session context, show loading/empty/error states, and discard stale responses on tenant changes. A failed or uncertain payment should be reconciled via original request replay or authorized history; do not automatically issue a new key. Display cash collected totals separately from billing period balances. Avoid sharing receipt details with unauthorized users. Receipt rendering/delivery belongs to PAY-05 or downstream work.

Rollback-only SQL regression records synthetic cash with real RPCs; exercises empty results, owner/delegated collectors, one transaction with two allocations, exact receipt lookup and normalization, date bounds, same-timestamp cursor, full-scope totals, tenant separation, restricted/revoked access, malformed identifiers, archived student history and unchanged ledger/audit counts across reads. Pre-merge and post-merge CI passed; hosted Postman acceptance and concurrent stress remain pending. No production change. Next PAY-03.7 integrated Postman collection and PAY-03.8 verification/handoff. Do not release real cash collection until acceptance and PAY-04 concurrency/retry gates.

## Verified development deployment — 2026-12-14

PR #56 merged at fa05490609370d4b835643494ab4fa97316aedc1. Both pre-merge and post-merge CI passed (post-merge 49223178238 / 49223178288). Exact reviewed blob c500e970c13bb900f41e642631d8e10ce0103687 applied as 20261214055851_pay_03_payment_history; filename reconciled unchanged. Verified authenticated execute and no anonymous execute for both history and receipt RPCs. Zero transactions and allocations; two unchanged synthetic obligations and 297 unchanged audit records across deployment. Existing advisor findings unchanged: 20 authenticated GraphQL discoverable tables, private registration no-policy info, leaked-password protection disabled. No production changes or cash recording during deployment.
