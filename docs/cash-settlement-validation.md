# PAY-03.4 — Cash settlement validation and preview

Deployed to development. The recording API already enforces full settlement. This slice adds a read-only preflight quote for selecting obligations and shares the exact payable-selection rules with the locked cash writer. It does not alter the previously approved fee policy or recorded obligations.

## API

POST /rest/v1/rpc/preview_cash_payment with the signed-in user JWT and publishable key.

```json
{"target_institute_id":"<uuid>","target_student_id":"<uuid>","obligation_ids":["<uuid>","<uuid>"]}
```

Returns status READY, binding false, student_id, currency LKR, obligation_count, total_amount, and items ordered by obligation UUID. Each item includes obligation_id, class_id, period_start, period_end, due_date, amount and currency. One to 50 distinct nonnull obligation IDs for one student and institute; no zero-value or settled items. Owners and active staff with PAYMENT_RECORD and a live session are authorized. Historical archived student/class obligations remain eligible. The quote is nonbinding, creates no ledger or audit record and does not reserve obligations. The institute lock covers one request only. No client collector or amount input is needed for preview.

Show the server total and item breakdown before cash confirmation. Submit record_cash_payment with the same selected IDs, confirmed cash amount and a persisted request UUID. The writer revalidates the payable selection while holding the institute lock; it never trusts the quote or skips a settled item. A mixed paid/unpaid selection is rejected in full. Same-intent replay by the original authorized collector still occurs before checking whether the selection is currently unpaid. The existing recording response shape and grants are preserved. The internal validator has no client EXECUTE grant.

| Error | Meaning and action |
|---|---|
| 42501 | Invalid session/permission; stop |
| 22023 INVALID_PAYMENT_SELECTION | Empty, oversized, multidimensional, duplicate, null, wrong tenant/student or zero-value selection; refresh |
| 22023 INVALID_CASH_AMOUNT | Amount outside exact positive supported bounds |
| 22023 PAYMENT_AMOUNT_MISMATCH | Cash total differs from full selected obligations; reconfirm |
| 23505 OBLIGATION_ALREADY_SETTLED | Refresh fee balances and history; no new cash collection against settled items |
| 22023 PAYMENT_REQUEST_CONFLICT | Reconcile the original intent; do not reuse its key for another payment |

## Failure handling and verification

New rollback-only SQL regression tests cover deterministic quote amounts and item ordering, nonmutating previews, invalid selections, multidimensional arrays, authorization, rejection of mixed settled/unsettled selections, unchanged replay after payment, and forced audit-insert failure after header/allocation insertion. The fault injection is scoped to disposable CI database cls02_ci; it confirms that a failed audit leaves no payment, allocations or audit event, leaves the obligation payable and permits reuse of the original failed request key. No fault injection is deployed. The earlier cash writer tests remain in CI and are run against their original migration boundary; the new tests exercise the revised writer. Pre-merge and post-merge SQL CI passed; hosted HTTP acceptance pending. No parallel stress testing or real device testing yet.

PAY-03.5 must replace the provisional GENERATED_OBLIGATIONS_ONLY query with allocation-derived balances. Real payment collection UI remains gated until ledger-based balances and integration acceptance. Receipt document generation, card activation, notifications, offline recording and adjustments remain out of scope. No production change. Review/merge before deploying this candidate to development.

## Verified development deployment — 2026-12-14

PR #54 merged at a08136b31abdf23534700f30340bf81b11f6b6e7. Pre-merge and post-merge CI passed (post-merge SQL 49221201577 and repository 49221201543). Applied exact reviewed blob a05fdec252b28869c836f3cfa1470b1e741de7e9 as 20261214054447_pay_03_settlement_validation; candidate filename reconciled unchanged. Public wrapper is invoker; authenticated preview execute permitted, anonymous execute and direct internal validator execute denied. Zero transactions/allocations, two unchanged synthetic obligations and 297 unchanged audits. Security advisor findings unchanged: authenticated GraphQL discoverability of 20 tables, private registration no-policy info, leaked-password protection disabled. No production changes or cash recording during deployment.
