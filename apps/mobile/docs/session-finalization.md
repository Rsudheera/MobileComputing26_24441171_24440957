# MOB-15.4 — Session Finalization & Absent Marking

## User flow and authorization

Scan → choose class and dated session → View session register → **Review session finalization**. The existing ATTENDANCE_RECORD permission gate remains in force and both backend RPCs independently check live user, membership, institute and permission. No payment-only access.

The screen fetches `preview_session_finalization` and shows **the complete backend preview roster**, not a filtered or paginated subset of the register. Present students retain their original attendance; date-effective Not marked roster students are clearly identified as **Will become Absent**. Show server counts and session context. The administrator must separately acknowledge (a) reviewing all students / proposed absences and (b) that the lesson actually took place, then confirm again in the final dialog.

Only `finalize_session_attendance` with the exact unmodified 64-lowercase-hex preview fingerprint and `held_session_confirmed:true` commits. Server checks ended SCHEDULED/COMPLETED session and re-evaluates the roster atomically; session is COMPLETED, closure is created, remaining date-effective Not marked are stored ABSENT with method FINALIZATION, and audits are written. No automatic absence on timetable end, opening the register, or reading a preview.

## Safety and status behavior

- `PREVIEW` is nonbinding, requires fresh full-roster review and two checkbox attestations; no client-side absence writes.
- `FINALIZED` is a new committed closure; `ALREADY_FINALIZED` shows the original committed summary without claiming the current user finalized it or creating duplicate absence/audits.
- `PREVIEW_CHANGED`, `ROSTER_REVIEW_REQUIRED`, `SESSION_NOT_ENDED`, `SESSION_NOT_HELD`, `LEGACY_FINALIZATION_UNSUPPORTED`, `INVALID_SESSION` are nonwriting outcomes. Reject stale preview/confirmation and require new preview/review before any subsequent attempt.
- Network interruption has an **unknown** outcome; refresh register + finalization preview to reconcile, never blindly replay.
- Account/institute/session change or backgrounding clears preview and review acknowledgments, and pending responses cannot update a different context.
- Payment is displayed separately in the register; backend finalization uses **date-effective enrolment**, independent of unpaid/ungenerated fees. Do not infer absence from payment status.
- Once finalised, the register shows effective attendance records; original closure counts remain historical. Later audited corrections are MOB-15.5, not part of this PR.
- No notifications/SMS, offline writes, billing/card changes, direct database mutations or Supabase migrations.

## Acceptance before merge

Run in `apps/mobile`: `flutter pub get`, `flutter analyze`, `flutter test`, `flutter run`.

With **approved synthetic** development fixtures:
1. Preview a genuinely held, ended synthetic SCHEDULED session, confirm full unfiltered roster and proposed absent students; no data changes on preview or Cancel.
2. Verify final button disabled until **both** distinct attestations; then final dialog shows exact count before committing.
3. Explicitly finalize once; expect server `FINALIZED`, immutable Present, new ABSENT/FINALIZATION for each Not marked date-effective student; original payment state unchanged. Refresh register to see stored statuses.
4. Revisit already-finalized session; expect `ALREADY_FINALIZED` original summary and no new audits/absences.
5. Simulate roster changes between preview and commit: `PREVIEW_CHANGED` must clear checks and require fresh preview. Test early/nonheld, cancelled/rescheduled, legacy, cross-institute, payment-only staff, and permission revoked.
6. Force a transport failure after submission: outcome must be shown as unknown until a fresh preview/register reconciliation; no automatic retry.
7. Switch institute/account and background the app during preview/finalize; never show another tenant's results.

**Important:** Finalization can create persistent synthetic Absent records. Only run the actual committing step on explicitly authorized, genuinely held synthetic fixtures after reviewing its effects. Do not finalize real sessions just because their scheduled end passed. The policy of counting date-effective unpaid students as Absent after explicit confirmation requires approval before production.

No CI/device acceptance has been asserted by the author environment.
