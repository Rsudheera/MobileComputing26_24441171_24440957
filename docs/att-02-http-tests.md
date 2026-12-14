# ATT-02.4 — Hosted QR attendance acceptance and frontend handoff

Collection: [att-02-card-attendance.postman_collection.json](../supabase/tests/postman/att-02-card-attendance.postman_collection.json). 50 ordered requests, including 17 attendance recording calls, one iteration only. Development attendance API deployed as 20261214121706_att_02_card_attendance_api; ATT-02.3 concurrent SQL tests passed. JSON and embedded JavaScript syntax checked; hosted execution pending.

## Environment and explicit fixture consent

Reuse the PAY/CARD development environment: baseUrl https://gbyvposqacszorbagsuy.supabase.co, publishableKey, ownerAEmail, ownerAPassword, ownerBEmail, ownerBPassword, staffEmail, staffPassword, ownerAInstituteId, ownerBInstituteId. Set allowFixtureCreation=YES and new attendanceDeploymentConfirmed=YES, attendanceImmutableFixturesAccepted=YES, attendanceCashFixturesAccepted=YES, attendanceRetainedFixturesAccepted=YES only if you agree to permanent test records. Prior payment/card opt-ins are not required. Dedicated synthetic institutes, distinct accounts, active owner/staff memberships and Asia/Colombo timezone are checked before business writes. No service key or real student/cash data.

Run before 22:00 Sri Lanka time, with at least one future local date remaining in the same month. All requests must finish before 22:00; the collection enforces this cutoff and same-day continuity. Today's synthetic session is 23:00–23:45 local (future scheduled start) and tomorrow's session is 16:00–17:00. This exercises the provisional same-day early-arrival policy without waiting for a class to start, and permits a valid future-session cancellation attempt to reach the attended-session guard. Do not run in parallel with other test suites or actual institute payment operations. If any failure occurs after a write, stop and inspect the existing fixtures; do not rerun blindly.

## Fixture lifecycle and retention

One new ATT2-tagged student/class, two scheduled sessions, one enrolment starting today, one current-month full LKR 2000 obligation, one payment and allocation, initial card and replacement. One Present row through the first token is retained. The replacement token is revoked, tomorrow's unrecorded session cancelled, enrolment end is shortened to tomorrow (exclusive) preserving today's historical eligibility. The attended session remains SCHEDULED, and its synthetic student/class remain active/unarchived: the existing guard forbids cancellation or rescheduling of attended sessions, and class archive requires scheduled sessions resolved. Do not delete, reverse, backdate or alter attendance/payment records to force cleanup. No real student or active token left; the synthetic attended session is a candidate fixture for ATT-04 finalization and subsequent archive. Its scheduled status may persist after end until finalization is implemented. This is intentional and requires separate opt-in.

## Coverage

First validates today's card without writing, rejects future-day check-in, malformed/null/unknown tokens, unknown session, unsupported roster method, foreign caller, anonymous and invalid JWT. The first owner QR scan must return RECORDED and exact server-assigned row with student/session/class/obligation/enrolment/original card/recorder/time/method. Repeated scan and manual QR token input must return ALREADY_MARKED with identical original row. Staff follows actual ATTENDANCE_RECORD permission (no grant change); staff without it denied. Reject cancellation and rescheduling of attended future-start session (55000 SESSION_HAS_ATTENDANCE). Replace card, reject old token, confirm new token returns original attendance unchanged, replay replacement without extra token, revoke successor, reject it. Cancel unrecorded future session and reject scan, withdraw enrolment preserving attended day, confirm original receipt, LKR 2000 daily cash delta and two retired card versions. The final verification of private attendance row/audit counts is independent read-only SQL after reported acceptance; no privileged client reads. Existing SQL tests cover actual concurrent writers, audit rollback, auth expiry and tenant races; hosted suite does not repeat these concurrent cases or simulate elapsed clock boundaries. No SMS.

Raw QR tokens are used in run-local variables only and cleared on completion and handled preflight/assertion failures. Requests/responses and runner history can still contain tokens and JWTs; disable persistence where possible and do not export or share raw responses, console dumps or screenshots containing credentials/token values. Runtime invalid JWT is generated rather than embedded in source.

## Expected independent reconciliation

| Metric | Verified before | Expected after one successful run |
|---|---:|---:|
| Payment headers | 5 | 6 |
| Allocations | 6 | 7 |
| Fee obligations | 9 | 10 |
| Recorded and allocated LKR | 10400 | 12400 |
| Card versions | 5 | 7 |
| Stored active card versions | 0 | 0 |
| Attendance records | 0 | 1 |
| RECORD_CARD_ATTENDANCE audits | 0 | 1 |

Baseline 377 overall audit events; other fixture operations add audits. New card audit counts: one issue, one replacement, one revoke; one payment audit. Confirm attendance references version 1 REPLACED, not version 2 REVOKED; verify one exact matching attendance audit, no duplicate or ledger discrepancy, retained synthetic session/class/student and cancelled future session. Do not claim full acceptance before user reports Postman pass and database inspection confirms expected counts.

## Frontend handoff (Ruwan)

See [atomic attendance API](card-attendance-api.md) and [concurrency contract](attendance-concurrency.md). Call record_card_attendance with selected institute/class/session, exact opaque QR token and QR_SCAN or TOKEN_INPUT. Use user JWT and publishable key, ATTENDANCE_RECORD permission, scanner debounce/in-flight lock, context change guard. Do not use preview VALID as check-in confirmation. RECORDED indicates newly committed Present; ALREADY_MARKED returns same original row including recorder, timestamp, method and original card. Render safe student name/code, preserve server data; do not mutate attendance or send messages on duplicate. Invalid current token/session gives recorded:false, not proof that no attendance exists; display clear reason. Transport timeout means unknown, not failed or successful check-in; retry same context/token while eligible; if invalidated, future authorized register read is needed. No raw token logs, analytics, public URLs or general cache. No offline or optimistic Present. Provisional timing is local session day, SCHEDULED, before end; same-day early arrivals allowed. Confirm actual timing/late/exception policy before real release. ATT-03 register/manual attendance, ATT-04 finalization/absence/correction, notification outbox/deduplication, offline/device tests and gateway logging/rate limits remain separate. No new schema, hosted business writes by assistant, production changes, SRS or tracker edits.
