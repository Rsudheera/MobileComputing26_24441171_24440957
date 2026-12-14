# PAY-03.2 — Full-settlement payment allocations

Deployed to development (allocation schema only). Extends the immutable cash transaction header from PAY-03.1 with the itemized linkage to fee obligations. No cash recording RPC or settlement UI yet.

| Field | Contract |
|---|---|
| id | UUID primary key |
| institute_id, student_id | Same institute/student required on both references |
| transaction_id | Composite FK to payment_transactions |
| obligation_id | Composite FK to fee_obligations; unique within institute |
| amount | Positive exact LKR amount, must equal the immutable obligation amount |
| created_at | Server timestamp default |

One payment transaction can have multiple allocations for the same student's classes/months. Each positive obligation can be allocated once only. Zero-fee obligations cannot produce cash allocations. Direct client INSERT/UPDATE/DELETE/TRUNCATE denied, SELECT scoped by PAYMENT_RECORD and existing tenant RLS. Trusted insertion locks active institute then checks the full obligation amount; cross-student and cross-tenant links rejected by composite FKs. Updates, deletes and truncation prohibited by triggers. No changes to original obligation snapshot.

Two deferred constraint triggers on header and allocation INSERT enforce at transaction commit that at least one allocation exists and the allocation sum equals the header amount. Missing items, overpayment, underpayment and orphan headers fail the entire transaction. Trigger-only private definer checks the entire ledger independent of caller RLS; direct execution denied. No application entry point. Existing header table must be empty when this migration is applied; if not, stop and explicitly reconcile rather than manufacture historical allocations. The hosted header count was verified as zero on 2026-12-14.

Example: LKR 1200 obligation + LKR 2000 obligation -> one LKR 3200 header and two exact allocations; a transaction with only LKR 1200 allocated or a LKR 3199 header fails. Full settlement does not require paying every outstanding obligation at once; select one or more full obligations of one student. No discounts, part payments, waivers, reversals, adjustments or zero-value cash transactions.

## Next API gate

PAY-03.3 must authenticate live session and PAYMENT_RECORD via lock_people_actor, derive collector and total on server, validate the chosen student and obligation IDs, lock institute and use transaction/request identity for safe replay. Insert header, all allocations and audit event in one transaction. The database guards provide defense in depth, not a substitute for RPC authorization. No client-supplied collector, timestamps or financial truth. Until PAY-03.5 updates queries, GENERATED_OBLIGATIONS_ONLY remains provisional; do not expose a collection UI yet. Receipt rendering and entitlement/zero-fee rules remain downstream. PAY-04 concurrency and idempotency stress acceptance remains.

## Verification

Rollback-only regression tests exercise two full allocations on one header, foreign tenant/student IDs, invalid and zero amounts, duplicate settlement, partial allocation, deferred missing/under/over totals, atomic rollback, immutability, owner and staff RLS, restricted/revoked access and grants. Deferred checks are forced using SET CONSTRAINTS ALL IMMEDIATE within isolated tests, then rollback; actual HTTP atomic commit and concurrent stress remain pending. The CI sequence applies the allocation migration after the prior header-only regression, so that historical schema-only fixtures do not violate the new allocation constraints. Allocation regression and existing postconditions run after it. No candidate deployment until review/CI, reconcile actual hosted migration version. No actual payment writes or production changes.

## Verified deployment — 2026-12-14

PR #52 merged at 448faf63fb9c2fc6aefeb28600997e68bccb33ff. Pre-merge and post-merge SQL and repository CI passed (post-merge 49219290719 / 49219290623). Exact tested blob 16e1db28336921a81885e59f3836929b7f47c3ba applied as 20261214052913_pay_03_payment_allocations; filename reconciled unchanged. Verified RLS, no anon SELECT or authenticated INSERT, both deferred total checks enabled, zero transactions and allocations, two unchanged synthetic obligations and 297 unchanged audits. Security advisor reports authenticated GraphQL discoverability for 20 tables, private registration no-policy info and leaked-password protection warning. No production or financial writes.
