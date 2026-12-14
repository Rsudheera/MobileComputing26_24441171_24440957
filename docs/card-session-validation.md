# CARD-03.1 — Selected-session QR validation backend

Candidate migration 20261214100000_card_03_session_validation.sql; deployed to development. Project task CARD-03 addresses SRS CARD-02/03, ATT-01 and the validation part of AC-05/06. SRS v1.1 section 9 requires selected class and dated session, authorized administrator, explicit valid/expired/revoked/wrong-class/wrong-institute/unknown results; ATT-02 separately requires one Present record per student/session. This slice is eligibility validation only.

## API

POST /rest/v1/rpc/validate_class_card with user JWT and publishable key:

```json
{"target_institute_id":"<uuid>","target_class_id":"<uuid>","target_session_id":"<uuid>","qr_token":"<64 lowercase hex characters>"}
```

The public invoker wrapper calls a private definer which obtains the existing live-session and institute lock using ATTENDANCE_RECORD. Payment-only staff cannot scan; attendance-only staff need not have PAYMENT_RECORD. The internal evaluator is invoker, revoked from all clients, for later atomic attendance integration. No new permission, table, financial or audit write. A denied authorization raises 42501; invalid business results return a JSON object with exactly status, valid:false and binding:false. No rejected result includes any student, card, other tenant or payment identifiers. Token digest lookup is global only to distinguish WRONG_INSTITUTE when the caller possesses the exact opaque high-entropy token and already passed authorization for their selected session. Do not expose a generic card lookup.

| Status | Meaning |
|---|---|
| INVALID_SESSION | Missing, foreign or wrong selected class/session combination |
| SESSION_NOT_OPEN | Cancelled, superseded or finalised session |
| CLASS_INACTIVE | Archived selected class |
| INVALID_TOKEN | Not exactly 64 lowercase hexadecimal characters |
| UNKNOWN_CARD | No matching digest |
| WRONG_INSTITUTE | Matching token belongs to another institute; no details disclosed |
| WRONG_CLASS | Card does not cover selected class |
| REPLACED / REVOKED / EXPIRED | Lifecycle invalid, using existing terminal precedence and institute-local expiry |
| OUTSIDE_COVERAGE | Session local date outside half-open paid period or immutable eligible date evidence |
| STUDENT_INACTIVE | Student archived |
| ENROLMENT_INACTIVE | No date-effective enrolment covering selected session |
| PAYMENT_REQUIRED | Missing positive full allocation (defensive check) |
| VALID | All current eligibility checks passed for selected session |

VALID returns status, valid:true, binding:false, institute_id, class_id, session_id, session_date, card_id, card_version, obligation_id, enrolment_id, student_id, student_code, student_name, period_start/end, checked_at and session_is_today. No raw token, digest, contact details or payment amount. SCHEDULED or unfinalised COMPLETED are eligible for preview, not automatic attendance recording. Session date may be future or earlier within a still-valid period: validation is nonbinding, session_is_today is informational, not an authorization grant for check-in. The SRS does not define an exact scan time window; ATT-02 must define and enforce actual check-in timing and register state before writing, rerun this evaluator under the same lock in its own transaction, and never trust client-provided validation results.

Conservative coverage decision: use the immutable paid eligible_dates plus current date-effective enrolment. Newly added or rescheduled dates not in the paid snapshot fail closed even if inside the month; do not silently modify fee obligations or collect again. Same-day replacement session may qualify if current status and other checks pass. Cross-date rescheduling entitlement needs an explicit agreed policy before release; no cancelled-session adjustments/refunds are introduced. Date-effective enrolment respects half-open start/end independently of terminal status because the status describes the record lifecycle, not necessarily coverage on the selected date. Current student/class archive is also checked.

## Regression and release gates

Rollback SQL CI tests use real payment/card APIs and simulated JWT claims, verify valid selected session, malformed/unknown token, mismatched session/class/tenant, outside eligible dates/month, cancelled/rescheduled/finalised session, attendance-only vs payment-only staff, revoked permission/invalid session, replaced token invalidation and valid successor, revocation, expired card and withdrawn/archived student. Verify no extra financial/card/audit writes from validation. No hosted QR tokens or fixture data used by the assistant. Pre-merge and post-merge CI passed. No Supabase deployment of candidate until reviewed merge; CLI/psql unavailable in local environment; connected Supabase database/RLS docs consulted, current changelog not accessible. No live gateway or rate-limit tests. Keep raw tokens out of app logs/analytics, use HTTPS and user JWT, do not save response bodies containing tokens, and verify gateway/log retention and rate limiting before production.

Next proposed slices: CARD-03.2 scan safety and concurrency (including revocation/replace while validating, explicit reschedule coverage policy and check-in window coordination); CARD-03.3 hosted integration and frontend contract. ATT-02 will add atomic Present recording with unique student/session and historical card ID, plus separate notification event work. No offline scanning, actual attendance writes, SMS, QR rendering, automatic card activation, public lookup or production changes. SRS and external tracker unchanged.

## Verified development deployment — 2026-12-14

PR #69 merged at 6ecf16db02b9b42543c968b55c92437c9d78c251. Pre-merge SQL/repository CI 49260617705 / 49260617703 and post-merge 49260930178 / 49260930134 passed. Exact reviewed blob d309bf078801045919ff7c478e5f1daa321ef32f applied as 20261214101032_card_03_session_validation; filename reconciled unchanged. Verified authenticated execution, anonymous denial, private evaluator denied to clients, public wrapper SECURITY INVOKER. Three card versions, four payments, five allocations, eight obligations, LKR 8400 cash and 352 audit events unchanged. Advisor findings unchanged (two intentional private no-policy findings, 20 authenticated GraphQL discoverable tables, leaked-password protection disabled). No hosted scan, business write or production change. See [scan concurrency regression](card-validation-concurrency.md).
