# MOB-15.5 — Audited attendance corrections and history

## Entry point

Scan → choose class and session → View session register → on **finalized** sessions select **History / Correct** on a student with an existing attendance ID. Requires ATTENDANCE_RECORD and a protected backend session closure. This screen does not reopen the session and cannot edit a Not marked row in an unfinalized register.

## Original versus effective evidence

The register's **attendance_status** is the latest effective status after append-only corrections; **original_attendance_status**, original QR/manual/finalization method, card ID, recorder and recorded_at remain unchanged. The history list shows immutable correction version, from/to, reason, author membership and timestamp, ordered newest first with backend keyset pagination (`before_version`). It does not include the private `request_id`. A corrected Present whose original method is FINALIZATION is **not** a QR scan.

## Creating a correction

A staff member reviews the selected student, effective status/version, original method/time and class/session. The only new transition offered is to the opposite status (PRESENT ↔ ABSENT). A factual reason of 5–240 trimmed characters without controls, an attestation checkbox, and a second confirmation dialog are mandatory. The app persists the exact `request_id` UUID, target context, expected_version, corrected_status, and reason in encrypted device storage **before** sending `correct_session_attendance`; authorization and eligibility are enforced on the backend.

Present corrections require a positive obligation, immutable coverage and exact payment settlement **as of original session closure**. A current PAID label does not prove closure-time entitlement. No payment override, card modification, retroactive grace or notification follows a correction.

`CORRECTED` is a new append-only event. `EXISTING` is an idempotent replay of the same request (not a new event; it may be older than current effective status). `VERSION_CHANGED` and `NO_CHANGE` are nonwriting; use the refreshed register to review a new intent. `PAYMENT_REQUIRED`, `SESSION_NOT_FINALIZED` and `ATTENDANCE_NOT_FOUND` do not create corrections. A known outcome clears the locally persisted intent and requires returning to the register before a new edit.

On ambiguous transport loss, do **not** assume success or failure. Keep the exact encrypted UUID/payload; refresh register/history, then deliberately **Retry exact pending request** if reconciliation is inconclusive. Never silently generate a new request ID. Scope pending intents to account/institute/class/session/attendance ID. Pending intents block new correction creation for that row. Backgrounding clears visible private state and requires reopening.

## Backend contract

- `correct_session_attendance` with institute/class/session/attendance/request IDs, expected_version, corrected_status, correction_reason.
- `list_attendance_corrections` with institute/class/session/attendance ID, optional before_version and page_size.
- Both require live ATTENDANCE_RECORD, authenticated execution, and the backend institute lock. No direct table reads/writes.
- Backend preserves original attendance and frozen closure summary, audits the correction in the same transaction. Do not issue SMS/guardian notifications in this slice.

## Acceptance

Run from `apps/mobile`:

```powershell
flutter pub get
flutter analyze
flutter test
flutter run
```

Use only approved synthetic finalized sessions and records. Test both directions (paid-at-closure ABSENT→PRESENT and PRESENT→ABSENT), mandatory reason/confirmation, no-change and stale version, identical-key retry after lost response, two or more paginated history pages, preserved original method/card/time, current effective register summary, cross-tenant/payment-only staff denial, nonfinalized/legacy sessions, background/account switch, and local storage interruption. Confirm no notification, payment, card or closure mutation.

**Policy gate:** finalized-only corrections and settlement strictly by closure time are backend implementation choices requiring agreement before production.

This frontend PR requires no Supabase migration and does not itself run hosted writes.
