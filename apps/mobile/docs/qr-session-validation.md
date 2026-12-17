# MOB-14.3 — QR scanning and selected-session validation (Flutter)

## Implemented
- Dedicated **Scan** navigation destination available only with ATTENDANCE_RECORD, not PAYMENT_RECORD alone.
- Explicit institute-scoped class and dated session selection; refresh class/session context and discard stale asynchronous results on tenant, user, class, session or app lifecycle changes.
- Camera QR scanning using `mobile_scanner` on Android/iOS and supported web/macOS platforms. Windows and Linux desktop show a clear unsupported-camera message and do not claim scanning availability. Android CAMERA and iOS NSCameraUsageDescription configured.
- One-shot scan: camera stops when a code is detected, no duplicate in-flight requests; exact 64 lowercase hexadecimal opaque token sent to authenticated `validate_class_card` RPC, never logged, copied, saved or embedded in URL.
- Only `VALID` results bound to the selected institute/class/session display student name and code; rejected results contain no student/card identifiers. Unknown transport or permission failure cannot be mistaken for a business rejection. Negative result statuses have explicit human-readable messages.
- **No attendance write**. Validation is `binding:false`, not a Present record, check-in approval or notification trigger; future or past session eligibility is just preview.

## Verification and acceptance
Run in `apps/mobile`: `flutter pub get`, `flutter analyze`, `flutter test`.

On a supported physical device: approve/deny camera permission, QR camera resume/background and duplicate frames; scan valid synthetic card in matching class/session; invalid token, UNKNOWN_CARD, WRONG_INSTITUTE, WRONG_CLASS, REPLACED, REVOKED, EXPIRED, OUTSIDE_COVERAGE, ENROLMENT_INACTIVE, SESSION_NOT_OPEN and permission denial. Change account/institute/session during in-flight validation; no stale PII should display. Verify attendance-only staff can load class/session selection and validate; payment-only staff do not see Scan. Validate a future session and confirm it explicitly does **not** mark Present. Offline scans fail closed, with no queued token or attendance write. Test Windows desktop unsupported state and Android/iOS camera permissions on device.

## Backend and security
Uses CARD-03 `validate_class_card`, which authorizes ATTENDANCE_RECORD server-side and returns `VALID` with `binding:false` only for an eligible session/card. No new Supabase migration, client-side token cache, payment write, attendance record, message or PDF/share changes. QR token possession by itself does not prove physical presence. Rate-limiting, gateway token log retention, offline scan policy, and actual attendance/check-in timing remain release gates under follow-up attendance work.

Camera plugin version: `mobile_scanner ^7.5.1`; `flutter pub get` must confirm compatibility with the project's local Flutter version.
