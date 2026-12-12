# PAY-02.1 — Monthly fee rule and preview

## Approved change — 2026-12-12

Owner confirmed the default fee policy: strictly more than 50% of scheduled class days = 100%; positive coverage up to and including 50% = 60%; zero coverage = no fee (when there is a known schedule). The owner subsequently approved configurable institute defaults and class-level overrides. The 50%/60% values are fallback defaults only. This is eligibility by enrolment dates, not actual attendance. Full settlement of the resulting obligation remains mandatory; it is not a partial payment, discretionary discount, waiver or grace balance.

This is an amendment to the SRS v1.1 fee calculation baseline (SRS PAY-01; tracker PAY-02). The original SRS file has not been edited by this PR. No change to cancellation-related fee adjustments: committed obligations must not be automatically recalculated.

## Configurable policy API (deployed to development)

Policy precedence: latest applicable class CUSTOM version; otherwise latest applicable institute CUSTOM version; otherwise system default (enabled=true, threshold=50, reduced rate=60). A class INHERIT version removes an override from its effective month onwards. Earlier versions remain available. The full rate is 100% and zero eligible days always gives zero. When reduced fees are disabled, any positive coverage pays 100%. Both configurable percentages are whole numbers from 0 to 100 inclusive.

Owner administrators only can set a policy. The new version starts on the first day of a current or future billing month, in the institute timezone; if the month has already started, choose a later month. Versions must be appended in strictly increasing effective-month order within each scope; editing, deleting, or backdating existing versions is not supported. This is a conservative implementation decision to prevent retroactive changes. Policy history is stored in monthly_fee_policies with owner-only tenant-scoped SELECT RLS and no client DML. Changes are audited in the same transaction. Staff with PAYMENT_RECORD can read the applicable policy and preview fees but cannot configure or read raw history.

POST /rest/v1/rpc/set_monthly_fee_policy, with the authenticated owner JWT and publishable key:

```json
{"target_institute_id":"<uuid>","target_class_id":null,"effective_month":"2028-02-01","policy_mode":"CUSTOM","reduced_enabled":true,"threshold_percent":50,"reduced_percent":60}
```

For a class override supply its UUID instead of null. To restore institute inheritance, supply the class UUID, policy_mode INHERIT, and null for reduced_enabled, threshold_percent and reduced_percent. The response contains the new version id, effective_from, mode and resolved policy. After a timeout, reload the version history to reconcile before retrying; duplicates are rejected rather than silently overwritten.

POST /rest/v1/rpc/get_monthly_fee_policy:

```json
{"target_institute_id":"<uuid>","target_class_id":null,"month_start":"2028-02-01"}
```

Response: source (SYSTEM_DEFAULT, INSTITUTE, CLASS), policy_id and effective_from (null for fallback), reduced_fee_enabled, eligibility_threshold, reduced_fee_percent. Owner history can be queried from monthly_fee_policies with an explicit institute filter and effective_from ordering.

### Flutter/admin configuration handoff

Add an owner-only Fee Policy section in institute settings and an optional override in class settings. Load the selected billing month's effective policy and show source/inheritance, existing future versions, effective month and a non-binding calculation example. Validate whole percentages 0–100; require confirmation before saving a new version and use the server result to show success. Disable the editor for staff; never rely on UI gating alone. Use existing user JWT, never service credentials. Refresh after saving; clear stale results on institute switch. Expose an explicit restore-inheritance action for class settings. Mobile/web UI is not implemented by this backend PR.

## Candidate preview API (deployed to development)

POST /rest/v1/rpc/monthly_fee_preview with authenticated user JWT and publishable key:
```json
{"target_institute_id":"<uuid>","target_class_id":"<uuid>","target_student_id":"<uuid>","month_start":"2028-02-01"}
```

Requires PAYMENT_RECORD (owner or delegated staff), active tenant/membership and confirmed live session. Tenant-scoped class and student identity checks; no direct table grants or contact data. The trusted helper uses the existing institute lock to serialize with supported class/session/enrolment changes. No mutation or audit event is created by preview.

Counts distinct local session_date values in the requested calendar month [start,next month). SCHEDULED and COMPLETED dates count; CANCELLED and RESCHEDULED originals do not. Multiple sessions on one date count once. Union of all effective enrolment periods for the student/class determines covered dates (start inclusive/end exclusive; status alone is not eligibility). Zero-day cancellations contribute nothing. Compare integers (eligible*100 > total*configured_threshold) without rounding the threshold; apply the configured reduced rate at equality or below when enabled. Resolve the policy as of the first day of the billing month. LKR amount rounded to two decimal places with PostgreSQL numeric arithmetic.

Response includes the resolved policy object (including source/version and percentages), even when the schedule or coverage is empty. Status PREVIEW with binding=false, period_start/end, class_id, student_id, scheduled_days/eligible_days, scheduled_dates/eligible_dates, rate_percent, fee_setting_id, fee_effective_on, base_amount, amount, currency, due_date. NO_ELIGIBLE_DAYS gives amount 0 and rate 0; NO_SCHEDULE gives null amount/rate, not an assertion of free tuition. Preview can change as the schedule or enrolment changes; never treat it as a committed balance or payment permission.

### Provisional design choices requiring review before obligation generation

- Fee version effective on first eligible scheduled date is used for this preview, with no fallback to a future version. This handles a class created mid-month; mid-month fee version changes and a consistent class-wide period fee selection need an explicit final policy before binding obligations.
- Monthly due day is clamped to month end, including leap years. Due dates are shown as configured even for a late join; whether to use a different deadline for late joins is not yet decided.
- The preview reads existing dated sessions, not projected timetable rules. Generate and verify a complete billing-month schedule before issuing obligations; a nonempty schedule alone does not prove completeness. A later cancellation or rescheduling may change an uncommitted preview; never rewrite a committed fee based on changes.
- CUSTOM cycle unsupported; no automatic fee adjustment, rounding across multiple periods or historical financial correction.
- Month range 2000–2099 is an implementation bound; no performance commitment.

## Test and rollout gates

SQL regression covers threshold (including odd counts, exactly half and zero), invalid counts, distinct dates, cancelled dates, withdrawal cutoff, leap day, numeric rounding, effective fee selection, no schedule, repeat preview, foreign IDs/tenant, delegated staff and revoked permissions. Additional assertions cover institute defaults, class overrides, inheritance reset, version history, invalid configuration, backdated and duplicate changes, owner-only mutation, audit history, direct write denial and cross-tenant policy access. CI runs on isolated PostgreSQL; hosted JWT/Postman and concurrency tests not run yet. Review the candidate migration and CI before deploying to development, then reconcile actual migration version. Do not apply to production.

Next: PAY-02.2 immutable fee obligation schema with tenant-safe references and uniqueness per student/class/month; PAY-02.3 binding generation after confirmed billing calendar/version policy and snapshot evidence (including the selected policy version and actual configured values); PAY-02.4 balance projections; hosted tests and handoff. No obligations, payments, receipts, cards, attendance or notifications are created in PAY-02.1.

## Development deployment — 2026-12-12

PR #38 merged at 6d64dc9c; post-merge SQL 48962836968 and repository checks 48962836914 passed. Applied exact tested blob 6c6e17432d58648fd2a66f35da1f47433ad37b48 as 20261212102720_pay_02_monthly_fee_preview. This branch reconciles the candidate filename without changing SQL. Verified zero policy rows, unchanged 11 enrolments and 242 audits, RLS enabled, no authenticated insert or anonymous configuration execute, default 60%, custom 75% and disabled 100% helper results. Hosted JWT/Postman acceptance still pending. Security advisor reports authenticated GraphQL schema discoverability for 17 tables including policy history (owner RLS), existing private table no-policy info and leaked-password protection warning. No production change.
