# PAY-02.1 — Monthly fee rule and preview

## Approved change — 2026-12-12

Owner confirmed that a student's eligible scheduled class days determine the monthly fee: strictly more than half = 100%; positive coverage of half or less = 60%; zero coverage = no fee (when there is a known schedule). Exactly half uses 60%. This is eligibility by enrolment dates, not actual attendance. Full settlement of the resulting obligation remains mandatory; it is not a partial payment, discretionary discount, waiver or grace balance.

This is an amendment to the SRS v1.1 fee calculation baseline (SRS PAY-01; tracker PAY-02). The original SRS file has not been edited by this PR. No change to cancellation-related fee adjustments: committed obligations must not be automatically recalculated.

## Candidate API (not yet deployed)

POST /rest/v1/rpc/monthly_fee_preview with authenticated user JWT and publishable key:
```json
{"target_institute_id":"<uuid>","target_class_id":"<uuid>","target_student_id":"<uuid>","month_start":"2028-02-01"}
```

Requires PAYMENT_RECORD (owner or delegated staff), active tenant/membership and confirmed live session. Tenant-scoped class and student identity checks; no direct table grants or contact data. The trusted helper uses the existing institute lock to serialize with supported class/session/enrolment changes. No mutation or audit event is created by preview.

Counts distinct local session_date values in the requested calendar month [start,next month). SCHEDULED and COMPLETED dates count; CANCELLED and RESCHEDULED originals do not. Multiple sessions on one date count once. Union of all effective enrolment periods for the student/class determines covered dates (start inclusive/end exclusive; status alone is not eligibility). Zero-day cancellations contribute nothing. Compare integers (2*eligible > total) without rounding the threshold. LKR amount rounded to two decimal places with PostgreSQL numeric arithmetic.

Response status PREVIEW with binding=false, period_start/end, class_id, student_id, scheduled_days/eligible_days, scheduled_dates/eligible_dates, rate_percent, fee_setting_id, fee_effective_on, base_amount, amount, currency, due_date. NO_ELIGIBLE_DAYS gives amount 0 and rate 0; NO_SCHEDULE gives null amount/rate, not an assertion of free tuition. Preview can change as the schedule or enrolment changes; never treat it as a committed balance or payment permission.

### Provisional design choices requiring review before obligation generation

- Fee version effective on first eligible scheduled date is used for this preview, with no fallback to a future version. This handles a class created mid-month; mid-month fee version changes and a consistent class-wide period fee selection need an explicit final policy before binding obligations.
- Monthly due day is clamped to month end, including leap years. Due dates are shown as configured even for a late join; whether to use a different deadline for late joins is not yet decided.
- The preview reads existing dated sessions, not projected timetable rules. Generate and verify a complete billing-month schedule before issuing obligations; a nonempty schedule alone does not prove completeness. A later cancellation or rescheduling may change an uncommitted preview; never rewrite a committed fee based on changes.
- CUSTOM cycle unsupported; no automatic fee adjustment, rounding across multiple periods or historical financial correction.
- Month range 2000–2099 is an implementation bound; no performance commitment.

## Test and rollout gates

SQL regression covers threshold (including odd counts, exactly half and zero), invalid counts, distinct dates, cancelled dates, withdrawal cutoff, leap day, numeric rounding, effective fee selection, no schedule, repeat preview, foreign IDs/tenant, delegated staff and revoked permissions. CI runs on isolated PostgreSQL; hosted JWT/Postman and concurrency tests not run yet. Review the candidate migration and CI before deploying to development, then reconcile actual migration version. Do not apply to production.

Next: PAY-02.2 immutable fee obligation schema with tenant-safe references and uniqueness per student/class/month; PAY-02.3 binding generation after confirmed billing calendar/version policy and snapshot evidence; PAY-02.4 balance projections; hosted tests and handoff. No obligations, payments, receipts, cards, attendance or notifications are created in PAY-02.1.
