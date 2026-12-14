# PAY-03.3 — Atomic cash recording RPC

Deployed to development. Authorized institute owners and staff with PAYMENT_RECORD can record physical cash against one student's selected positive fee obligations. Full settlement only, no partial payments or surplus, no card or online payment method. Existing historical obligations remain payable even if their student/class is archived; this preserves collection of previous charges and does not reopen enrolment. No actual fee payments made by this PR.

POST /rest/v1/rpc/record_cash_payment using publishable key and current signed-in user JWT:

```json
{"target_institute_id":"<uuid>","target_student_id":"<uuid>","obligation_ids":["<uuid>","<uuid>"],"request_id":"<uuid>","confirmed_amount":3200.00,"payment_reference":null}
```

The request UUID must be created once for the payment intent and persisted across uncertain retries. The selected IDs must contain 1–50 distinct nonnull obligation UUIDs. Order does not matter. Optional reference is trimmed; blank becomes null, raw length at most 120, no control characters. Confirmed amount is cash received for settlement, not cash tendered before change; positive, exact cents, bounded. The server independently calculates the total from immutable positive same-student and same-institute obligations. It rejects mismatches and already settled items; it does not silently skip them. No client collector, collection timestamp, receipt number or currency/method inputs.

## Atomic execution

The private SECURITY DEFINER checks live JWT session and permission via lock_people_actor, obtains institute and membership locks, and derives collector. The public wrapper is SECURITY INVOKER; anonymous execution revoked. For new requests insert one header, one full allocation per selected obligation and one audit event within the same transaction. Existing deferred constraints verify complete allocation at commit, immutable ledger prevents edits and uniqueness prevents double settlement. Result status CREATED with transaction and ordered allocations; receipt_number is a stable reference, not a generated receipt document. Success is only final after HTTP transaction commit. On same-actor retry with the identical normalized selection, amount, student and reference, return EXISTING with identical transaction and allocations; no new audit. Different actor or payload on same institute request UUID fails, even if another collector has payment permissions. New request UUID attempting a settled obligation fails. Cross-institute keys are scoped independently.

| Error | Handling |
|---|---|
| 42501 | No authorization/live session; do not mark paid |
| 22023 INVALID_PAYMENT_SELECTION | Refresh, select valid positive distinct obligations of one student |
| 22023 INVALID_CASH_AMOUNT / PAYMENT_AMOUNT_MISMATCH | Reconfirm exact server-calculated total |
| 22023 PAYMENT_REQUEST_CONFLICT | Reconcile original transaction; never retry a changed payload using the same key |
| 23505 OBLIGATION_ALREADY_SETTLED | Refresh actual payment history before collecting again |
| 23514 PAYMENT_ALLOCATION_TOTAL_MISMATCH | Commit failed; do not show success |

A different authorized collector must use payment history to reconcile uncertain receipt status, not reuse another collector's request key. Do not automatically generate a new key after timeout. Preserve and retry the same intent after checking current authorization. This is foundational replay protection; concurrent stress and offline recovery remain PAY-04 gates.

## Release boundaries

Do not enable real collection in Flutter yet: PAY-03.5 must replace provisional GENERATED_OBLIGATIONS_ONLY balances with ledger-derived balances; PAY-03.6 adds history/receipt read APIs; receipt documents/card activation, adjustments and offline recording are downstream. No new provider or notification calls. No cash reversals, refunds, discretionary discounts, grace or waiver. Tests are rollback-only SQL, cover owner and staff, exact total, duplicates, tenant/identity errors, zero and fractional-cent amounts, replay and mismatch, revoked/invalid session, atomic audit count and deferred checks. Pre-merge and post-merge CI passed; hosted HTTP, parallel stress and real device tests not run. Review before deploying development; no production changes.

## Verified development deployment — 2026-12-14

PR #53 merged at 1a2227a196fe80511daaa8f079b7d9bf8c0b768d. Both post-merge workflows passed (49220275018 SQL regression / 49220275054 repository checks). The exact reviewed blob 63c5fd68655c015dd00a3e6c3636fd55fdfa8253 was applied as 20261214053614_pay_03_cash_payment_api; filename reconciled unchanged. Verified public invoker, authenticated execute and no anonymous execute. Zero transactions and allocations, two unchanged synthetic fee obligations and 297 unchanged audit records across deployment. Existing advisor findings remain: 20 authenticated GraphQL discoverable tables, private registration no-policy info and leaked-password protection warning. No production change or payment recording during deployment.

PAY-03.4 adds a shared selection validator and nonbinding [cash settlement preview](cash-settlement-validation.md); replay and final confirmation remain in record_cash_payment.
