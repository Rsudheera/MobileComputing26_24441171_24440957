# MOB-13.5 — Monthly Fee Obligation Generation

## Purpose

Closes the mobile happy-path gap between classes/student enrolments and cash payments. The backend PAY-06 functions `preview_monthly_fee_batch` and `generate_monthly_fee_batch` are already deployed to development. No SQL migration or direct fee-obligation table writes are added.

## UI entry

**Payments → Generate monthly fees** is shown only to institute owner administrators with PAYMENT_RECORD permission; other staff can continue using the existing read-only obligations/payment screens. The screen uses the institute's IANA timezone for the **current local billing month**. Select 1–20 active classes, then tap **Preview monthly obligations**.

The full server preview enumerates up to 200 student/class pairs. It displays READY (new), EXISTING (immutable), SKIPPED (no date-effective eligible sessions), and BLOCKED (incomplete calendar/fee/policy), with counts, proposed amounts, dated session evidence, and student codes/names where the authorized student directory permits. If names cannot be resolved, student IDs remain visible and operators must verify them separately.

Review the **entire monthly session calendar** before issuance. A nonempty schedule does not imply it is complete. Any BLOCKED item disables generation; ZERO ready items creates no new batch. The server recomputes and checks every candidate under institute lock, preserving existing obligations. New obligations are limited to current institute-local month; no historical backfill, automatic generation, email/SMS, cash payment, receipt, card issuance, fee adjustment, or partial batch issuance.

## Confirmed generation

The owner taps **Review calendar and generate fees**, reads the immutable/new total and counts, then explicitly presses **Confirm calendar and generate**. The app constructs a single random UUID and persists the **exact unmodified server preview**, selected class IDs, local billing month, account/institute/membership and request key in encrypted device storage **before** invoking `generate_monthly_fee_batch` with `schedule_confirmed:true`.

For a backend-confirmed non-writing `BATCH_PREVIEW_CHANGED` or `BATCH_BLOCKED` error, the UI permits an **explicitly confirmed discard of that rejected request** after the operator reconciles balances. This option is never offered for ambiguous network errors or request-key conflicts.\n\nThe only recognized confirmed result is server `COMPLETED` with the matching request ID and counts. On confirmation, the encrypted request is cleared and the Payments balance screen is refreshed. An uncertain HTTP failure, changed preview, permission revocation or parsing failure retains the original protected request rather than creating a new one. A pending request blocks another batch preview and allows a deliberate **Retry exact original billing request** only after reviewing current obligation balances and confirming the original issue intent. The backend deduplicates by `(institute_id, target_request_id)` and rejects changed payloads. Never auto-retry or invent a replacement UUID on transport uncertainty.

If the secure storage cannot be loaded, all generation actions are disabled until reloading succeeds. Account/institute switch and backgrounding expire the visible preview; the encrypted request stays scoped for reconciliation when reopening.

## Test with approved synthetic development fixtures

1. Create active Mathematics class; configure positive MONTHLY fee effective on or before first scheduled date, complete the **current month** class calendar using dated sessions (not just timetable), and create date-effective enrolments.
2. Login as institute owner; Payments → Generate monthly fees → select class → preview. Check READY student codes, scheduled/eligible dates, exact LKR amount and count.
3. Cancel confirmation once and check no obligations created; then confirm generation with a complete month calendar and check `COMPLETED`, new fee obligations in Payments after refresh.
4. Re-preview and confirm that same class/student/month shows EXISTING; no duplicate obligation or new payment. The batch generation control should be disabled without READY items.
5. Add synthetic BLOCKED fixture (missing dated sessions/fee) and verify preview displays reason and no partial generation.
6. Force timeout after request reached backend; reopen app to find the same encrypted UUID and quote, reconcile in Payments and only deliberately retry exact request if needed. Verify request deduplication.
7. Verify PAYMENT_RECORD-only staff cannot see generation, and direct RPC unauthorized with 42501; also test tenant switching, old replies, app backgrounding, and student directory failure.
8. Run Flutter analyzer/full tests and device acceptance. After obligations exist, continue hot path: cash payment → receipt → QR card → attendance. Never treat ungenerated fee as free or create direct SQL rows.

## Commands

```powershell
git fetch origin
git switch feature/MOB-13.5-monthly-fee-generation
cd apps/mobile
flutter pub get
flutter analyze
flutter test
flutter run
```

**Status:** implementation and test cases committed; CI, Flutter runtime, physical device and actual Supabase hosted billing acceptance must be independently verified. Backend deployment itself is already recorded as PAY-06 in `docs/pay-06-monthly-billing.md`. Do not generate obligations for real students during testing.
