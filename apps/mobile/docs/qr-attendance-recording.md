# MOB-15.1 — QR attendance recording (mobile)

The Scan screen now offers **two explicitly selected modes**:

1. **Eligibility preview (default)**: calls `validate_class_card`, returns a nonbinding response. Never displays Present or records an attendance row.
2. **Record attendance on next scan**: only available after selecting a class and dated session. Requires an additional administrator confirmation that the student is physically present, then passes the exact scanned opaque token directly to `record_card_attendance` with `recording_method=QR_SCAN`.

The server revalidates the token and selected session inside its own transaction, enforces ATTENDANCE_RECORD, eligibility, the session's provisional local-day check-in window, unique institute/session/student and an audit event. The app does not send a student ID, membership ID, timestamp, fee, or optimistic Present update.

**RECORDED** (`created:true`) and **ALREADY_MARKED** (`created:false`) are the only cases displaying a confirmed attendance card. The second preserves the original method, timestamp and auditor, even when the original record was manual. All other statuses display a rejection without student PII or a Present indication. Unknown network/permission/parsing failures are not treated as confirmed or rejected attendance: advise checking the session register before retrying. Raw QR values are never logged, saved, put in a URL, or stored in widget state; camera is stopped after one detection.

Changing class/session, institute/account, or app lifecycle clears results and drops late UI responses. If a recording request already reached the server, hiding the result does not reverse its commit; use the register to reconcile. No offline queue, direct attendance table writes, notification dispatch, SMS or automatic finalization.

## Verification

From `apps/mobile` run:

```powershell
flutter pub get
flutter analyze
flutter test
flutter run
```

On Android/iOS verify the exact selected class and session, staff with ATTENDANCE_RECORD, explicit confirmation, server-side RECORDED, repeated valid scan ALREADY_MARKED without overwriting the first timestamp/method, malformed/replaced/revoked/wrong-class/wrong-tenant cards, and future/expired session CHECK_IN_NOT_OPEN. Confirm preview remains read-only and that no guardian message is sent. Test connection loss after submission and account/institute switch while a request is in flight. Before production agree the current provisional same-day-before-end check-in rule, and verify backend rate limiting, logging retention and device privacy. The register reconciliation UI is planned for MOB-15.2.

No database migrations and no live test payments, cards or attendance were created by this PR.
