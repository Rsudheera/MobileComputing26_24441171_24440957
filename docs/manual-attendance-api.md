# ATT-03.2 — Manual roster attendance

Candidate migration 20261214131000_att_03_manual_attendance.sql. Pre-merge and post-merge CI passed; deployed to development.

## Scope

SRS v1.1 ATT-03 requires manual attendance for students without a usable card, searchable roster, separate payment status and audit. No grace or fee-entitlement override. Section 11 allows optional card reference. ATT-04 handles absence and corrections separately. This implementation uses a positive fully settled obligation and immutable eligible session date; it does not require an issued or active QR card for manual attendance. Card revocation invalidates the token, not the paid entitlement. Authorized staff must independently identify the student physically present. Manual attendance must not be presented as a validated QR scan or a card reactivation.

## API

POST /rest/v1/rpc/record_manual_attendance with signed-in JWT and publishable key:

```json
{"target_institute_id":"<uuid>","target_class_id":"<uuid>","target_session_id":"<uuid>","target_student_id":"<uuid>","reason_code":"CARD_NOT_AVAILABLE"}
```

Allowed structured reasons CARD_NOT_AVAILABLE, CARD_UNREADABLE, CARD_NOT_ISSUED. Required reason is an implementation decision for auditing; no free text, raw token, supplied timestamp, recorder ID, attendance status or fee override input. Invalid reason returns 22023 INVALID_MANUAL_ATTENDANCE_REASON. Public SECURITY INVOKER wrapper delegates to private definer with empty search_path and existing live ATTENDANCE_RECORD helper/institute lock. Authenticated execution only, no direct table grants.

Before any write or duplicate confirmation, resolve exact selected session and class, tenant student, active student/class, date-effective enrolment, positive obligation covering selected date, immutable eligible_dates and exact full allocation/header. Missing/zero/unpaid obligation is PAYMENT_REQUIRED; session outside snapshot OUTSIDE_COVERAGE. No automatic absence for unpaid students. Other outcomes INVALID_SESSION, SESSION_NOT_OPEN, CLASS_INACTIVE, STUDENT_NOT_FOUND (unknown or foreign student), STUDENT_INACTIVE, ENROLMENT_INACTIVE, CHECK_IN_NOT_OPEN. Rejections disclose only status and false flags plus attendance:null. Permission/session failure 42501. No raw token or amount returned.

New check-in uses the same provisional rule as QR: SCHEDULED, institute-local session day, before scheduled end; early same-day allowed. No actual offline recording, late threshold or correction after finalization. Existing eligible duplicate can return ALREADY_MARKED beyond the new-write time window while session still available and unfinalized. Current eligibility failure does not imply no historical attendance; consult register.

RECORDED valid:true, recorded:true, created:true; ALREADY_MARKED valid:true, recorded:true, created:false. Both include original/saved attendance object, student_code/student_name. New row status PRESENT, method MANUAL_ROSTER, card_id null, paid obligation reference, enrolment, server time and actor. Existing QR or manual row returned unchanged across methods and actors; never overwrite card reference, timestamp or reason. Manual duplicate after QR card revocation is allowed if paid enrolment/coverage still meets checks, but old QR token remains invalid. Manual attendance does not alter card state or create a card, payment or entitlement.

## Storage/audit

Existing card_id becomes nullable; constraint requires null for MANUAL_ROSTER and nonnull for QR_SCAN/TOKEN_INPUT. Existing immutable row and unique institute/session/student key retained. Shared insert guard still verifies payment, enrolment and session; card lifecycle checked for QR methods, not manual. Existing QR audit payload shape preserved. Manual audit action RECORD_MANUAL_ATTENDANCE and after_data equals saved row plus manual_reason; no new audit on retries. New row and audit atomic. No SMS or provider call. Cancellation/reschedule guard still protects recorded sessions.

## Testing and handoff

Rollback SQL regression uses real paid obligations and current-day/future fixtures: unpaid/ungenerated/zero, wrong tenant/student/session, cancelled/finalised, uncovered date, invalid reason, payment-only staff/invalid session/revoked permission, attendance-only staff manual without a card, manual repeat, QR after manual and manual after QR, revoked QR rejection and unchanged manual duplicate, register projection, exact audit payload/ledger counts, grants and rollback. Expected two attendance rows, two payments/three allocations LKR 5200, two cards, seven audits. No hosted business records created. Pre-merge and post-merge candidate SQL CI passed. Dedicated concurrent manual-vs-QR races, rollback/audit-failure coverage and hosted acceptance follow ATT-03.3/04. Current Supabase changelog unavailable (web disabled); connected schema and existing reviewed functions inspected. No SRS/tracker edits or production rollout. Timing policy requires agreement before real use.

Frontend: authorized roster selection, verify student identity, show payment status separately, confirm reason, disable action while in flight; display Present only after RECORDED or ALREADY_MARKED acknowledgment. No cached eligibility trust, client-side mutation or notification on retry. Refresh register on completion/ambiguous transport loss; preserve original method and card if already marked. ATT-04 finalisation/absence/corrections and optional notification integration remain separate.

## Verified development deployment — 2026-12-14

PR #78 merged at ed63996384b282765f3d8b3413ede0f44d70d2f5. Pre-merge SQL/repository CI 49291487994 / 49291487932 and post-merge 49291964507 / 49291964549 passed. Exact reviewed blob 8959f42e5f4a5ca2c52445c3eafab53d25127f2b deployed as 20261214130251_att_03_manual_attendance; filename reconciled unchanged. Authenticated execute enabled; anonymous execute and direct attendance access denied; card_id nullable with method constraint. Existing one attendance, seven retired cards, six payment headers, seven allocations, ten obligations, LKR 12400 and 391 audits unchanged. Advisor findings unchanged: three intentional private RLS-without-policy informational findings, 20 authenticated GraphQL discoverable tables and leaked-password protection disabled. No hosted manual check-in or financial write. See [manual/QR concurrency](manual-attendance-concurrency.md).
