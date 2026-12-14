# ATT-03.4 — Hosted manual attendance and session register acceptance

Collection: [att-03-manual-attendance.postman_collection.json](../supabase/tests/postman/att-03-manual-attendance.postman_collection.json). 70 ordered requests, including 16 manual attendance calls and 16 register calls. One iteration only. Development register and manual recording APIs are deployed; PR #79 concurrency regression passed. Collection JSON and embedded JavaScript syntax checked; hosted execution pending.

## Environment and consent

Reuse the existing PAY/CARD/ATT development environment: baseUrl https://gbyvposqacszorbagsuy.supabase.co, publishableKey, ownerAEmail, ownerAPassword, ownerBEmail, ownerBPassword, staffEmail, staffPassword, ownerAInstituteId, ownerBInstituteId. Set allowFixtureCreation=YES and manualDeploymentConfirmed=YES, manualImmutableFixturesAccepted=YES, manualCashFixturesAccepted=YES, manualRetainedFixturesAccepted=YES only if you agree to permanent synthetic records. The earlier opt-ins are not required. Dedicated synthetic institutes, distinct accounts and live owner/staff memberships, and Asia/Colombo timezone are checked before business writes. No service key, real student or real cash.

Start and finish before 22:00 Sri Lanka time, with at least one future local date remaining in this month. Today's synthetic session is 23:00–23:45; tomorrow's is 16:00–17:00. This exercises the provisional same-day early-arrival rule. Do not run parallel fixture suites or actual payment activity. Stop on any failure and inspect existing records rather than rerunning blindly; immutable obligations, payments and attendance may already have committed.

## Fixtures and coverage

Create one ATT3-tagged class, three synthetic students, three enrolments, two sessions and two immutable LKR 2000 fee obligations. Student 1 pays one obligation in full; student 2 remains unpaid, student 3 has no generated obligation. Register must show all three independently of payment and never infer absence. Validate code/name literal search, case-insensitivity, whole-register counts, paging and cursor boundaries, invalid session and permission errors. Check unpaid/ungenerated/manual reason/unknown student/foreign/anonymous/invalid JWT and future-day recording denial. Staff behavior follows actual ATTENDANCE_RECORD grant without changing it.

Record student 1 Present manually with CARD_NOT_ISSUED and card_id null, verify different-reason retry and staff duplicate. Confirm no card has been automatically issued. Then issue one card for that same obligation and scan it; expect ALREADY_MARKED and exact original manual row. Revoke card, reject revoked QR and confirm manual duplicate still returns original settled attendance. Verify register metadata and minimal payment status. Cancel tomorrow's unrecorded session; its register must be unavailable with zero denominator. Withdraw all three enrolments with exclusive end tomorrow preserving today's historical roster. Verify historical register, one extra cash payment, original receipt, sole retired card version. The attended session remains SCHEDULED, class/students retained (no cancellation/archive of attended session). Two Not marked rows are intentionally retained for later ATT-04 finalisation. No new absence or SMS.

Raw token only used in run-local variables; clear on completion and handled failures. Runner/request history may contain QR tokens and JWTs. Disable persistence where possible; never share credentials, raw tokens, or full response/log exports. Invalid JWT generated at runtime. No privileged client reads or real data.

## Expected independent reconciliation after one successful run

| Metric | Before | After |
|---|---:|---:|
| Payment headers | 6 | 7 |
| Allocations | 7 | 8 |
| Fee obligations | 10 | 12 |
| Recorded/allocated LKR | 12400 | 14400 |
| Card versions | 7 | 8 |
| Stored active cards | 0 | 0 |
| Attendance rows | 1 | 2 |
| QR attendance audits | 1 | 1 |
| Manual attendance audits | 0 | 1 |

Baseline 391 audit events. One new RECORD_MANUAL_ATTENDANCE audit must match the saved row plus manual_reason CARD_NOT_ISSUED. No duplicate attendance or payment; original ATT2 attendance unchanged. Independently reconcile ledger, register fixture, card history and audit counts after developer reports results. CI and HTTP acceptance pending. SQL CI already exercises concurrent cross-method races and rollback; this collection is sequential HTTP, not a device or concurrent HTTP test.

## Frontend handoff

Use [session register](session-attendance-register.md) with scoped class/session, user JWT and ATTENDANCE_RECORD; maintain separate payment and attendance fields. Search and cursor reset on context changes; summary is whole register, not a page or final attendance rate. Not marked is not Absent. [Manual recording](manual-attendance-api.md) requires selecting student, verifying identity and structured reason; server independently checks paid coverage, enrolment, permission and provisional time window. QR and manual share one unique attendance record. Display Present only after server confirmation; ALREADY_MARKED retains original metadata. Refresh register after write or uncertain transport outcome; do not optimistically mark or send messages. No grace, unpaid/zero-fee entitlement, offline attendance, automatic absence or production release. Timing and reschedule-entitlement policy still need confirmation. ATT-04 finalisation/absence/corrections and notification outbox/deduplication remain separate. No new migration or hosted writes by assistant, SRS/tracker unchanged.

## Verified hosted acceptance — 2026-12-14

PR #80 merged at b7ae4bbadfb0aede14c00f810e03b06d0a286e97. Pre-merge SQL/repository CI 49294215341 / 49294215215 and post-merge 49297147392 / 49297147484 passed. Developer reported all Postman tests passed; Runner export not supplied. Independent read-only verification confirmed 37 matching migration filenames, seven payments, eight allocations, twelve obligations, LKR 14400 collected and allocated, eight retired card versions and zero active, two attendance rows and 411 audits. Zero payment allocation, payment audit and attendance audit mismatches. ATT3 has one original cardless MANUAL_ROSTER Present with exact CARD_NOT_ISSUED audit, a revoked subsequent card, three date-effective enrolments withdrawn with exclusive end 2026-12-15, and cancelled unrecorded future session. ATT2 original QR history retained. Both attended synthetic sessions remain SCHEDULED and are candidates for subsequent held-session finalization after their actual end times. Planned ATT-03 backend acceptance complete; notification, production timing and device acceptance remain separate. No new hosted writes or external tracker edits.
