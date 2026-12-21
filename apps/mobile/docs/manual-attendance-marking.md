# MOB-15.3 — Manual attendance marking

## Entry point and permission

Scan → select class and dated session → View session register. The existing ATTENDANCE_RECORD permission gate remains authoritative at the backend. Eligible unmarked roster students display **Mark Present** when the server's current register reports an open check-in window, active student, date-effective enrolment, PAID status and immutable date coverage. These UI checks are advisory; the authenticated `record_manual_attendance` RPC independently validates every business prerequisite under its own lock.

## Manual recording

Staff must verify the student is physically present, inspect their displayed code/name and selected session, and select one required audited reason:

- `CARD_NOT_AVAILABLE`
- `CARD_UNREADABLE`
- `CARD_NOT_ISSUED`

Only after confirmation does the app send `target_institute_id`, `target_class_id`, `target_session_id`, `target_student_id` and `reason_code` to the RPC. No QR token, client timestamp, card ID, fee override, recipient or attendance status is sent. No QR card is issued/reactivated.

The UI shows new Present only after `RECORDED`; `ALREADY_MARKED` preserves the original method, card and timestamp, including an earlier QR record. Invalid payment, unpaid/zero-fee, out-of-coverage, closed session, archived student, invalid enrolment and permission failures never become optimistic Present. After any acknowledgement or ambiguous network loss, the register is refreshed from page one for reconciliation. Unknown network outcome must not be treated as a definite rejection or trigger blind repeat.

No offline writes, SMS, guardian notifications, absent finalization or attendance corrections. Backend's provisional same-local-day before-session-end timing restriction remains unchanged.

## Verification

From `apps/mobile` run `flutter pub get`, `flutter analyze`, `flutter test`, and `flutter run` on a supported device.

Using approved synthetic development data, verify manual check-in of a paid, date-covered, physically present student; all three reason options; duplicate with original QR/manual record unchanged; unpaid, zero-fee, missing obligation, out-of-coverage and closed session controls; permission denial; refresh after network loss; tenant/account and session switching; and 50+ roster pagination. Check that no card or payment mutation and no SMS or notification occurs. No new migration or hosted business writes are part of this PR.
