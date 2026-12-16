# MOB-13.2 — Ledger-based fee obligations and balances

Backend baseline: PAY-03.5 deployed replacement of `list_fee_obligations` (PAY-02.4). This is a **read-only** Flutter slice. Requires PAYMENT_RECORD only; institute's owner automatically included. No cash writer, payment intents, card issue or receipt rendering in this PR.

The Payments destination is visible independently of Students, so PAYMENT_RECORD-only staff can view issued obligations without ENROLMENT_MANAGE. Filters: month range (from inclusive, to exclusive, maximum 12), status ALL/OUTSTANDING/UNPAID/PAID/OVERDUE/DUE_TODAY/UPCOMING/ZERO_FEE and student/class filters selected from currently loaded obligation records. Pages use the same paired after_due_date/after_id and scope. Cursor resets on all filter/month/tenant changes. Rows show student code, class code, current names, bill period, due date, settlement and due statuses, amount/paid/outstanding. Summary comes from server for **all** filtered rows, never summing only displayed page. Fiscal money display parses decimal text with no floating-point arithmetic; future financial intent must use exact minor units.

Repository refuses a response without PAYMENT_ALLOCATIONS, payments_supported true and LKR. PAID and ZERO_FEE are distinct. A zero outstanding due to cash settlement is not the same as a zero fee; no obligation does not imply zero debt. This does not reconstruct a historical ledger snapshot, and totals refer to obligation billing months, not actual collection dates.

No backend migration or privileged key. All RPC calls use signed-in JWT and institute-specific ID, with session recheck and stale request rejection after tenant scope changes. No optimistic state, offline financial writes or receipt promise. Follow-up MOB-13.3 integrates preview_cash_payment, record_cash_payment, recover_cash_payment with durable protected intent and exact amount validation.

Run flutter analyze/test, then synthetic development acceptance covering owner and payment-only staff, paid/unpaid/zero, 50+ pagination, due-date ties, month boundaries, stale scope switch, revoked permission and an empty collection.
