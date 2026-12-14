# PAY-02.3 — Confirmed monthly fee generation

Deployed to development. This is a server-calculated, explicitly owner-confirmed operation for one student/class/current institute-local billing month. No batch or scheduled generation, payment collection or obligation changes. Staff with PAYMENT_RECORD may preview/read but may not issue obligations. This restriction is a conservative design decision pending any delegated-issuance policy.

## API

1. Call monthly_fee_preview for the student/class/month. Show the exact scheduled and eligible dates, effective policy, amount and due date. The owner must verify that all intended billable class dates are generated and confirm the calendar. A nonempty schedule does not prove completeness; confirmation is administrator attestation, not automatic proof.
2. POST /rest/v1/rpc/generate_monthly_fee_obligation with publishable key and owner JWT. Arguments: target_institute_id UUID, target_class_id UUID, target_student_id UUID, month_start YYYY-MM-01, confirmed_preview (entire unmodified JSON result of preview), schedule_confirmed true. Never supply service credentials. The API locks the institute using the established actor helper and recalculates the preview, checking exact JSON equality. Client amounts, dates and rates are never inserted directly.
3. Response status CREATED and obligation row, or EXISTING and the same immutable row on replay (even if preview or schedule has changed). Existing lookup happens after authorization and tenant identity validation and before confirmation/month checks; historical replay is read-only. NO_ELIGIBLE_DAYS returns a null obligation; no-schedule is an error. A zero configured rate with positive eligibility can create a zero-value obligation; settlement/card semantics remain later work.

New issuance restricted to current billing month; no backdating or prebilling. Error 22023 details SCHEDULE_CONFIRMATION_REQUIRED, FEE_PREVIEW_CHANGED, NO_SCHEDULE, BILLING_MONTH_NOT_CURRENT, FEE_VERSION_POLICY_REQUIRED, LATE_JOIN_DUE_DATE_POLICY_REQUIRED. 42501 for authorization. Refresh and reconfirm changed preview. Existing obligations never recalculated. On timeout read/replay same identity. Audit each newly inserted row and owner calendar attestation in the same transaction; duplicate key and institute lock prevent supported concurrent writers from duplicating obligations.

## Deliberate limits pending final business policy

Only one fee version may cover all scheduled dates in the month; if mixed/missing, generation is refused rather than silently choosing a binding rate. If configured due date predates first eligible class day, generation is refused rather than creating an immediately overdue late-join obligation. The preview remains available for these cases. These guards are temporary conservative decisions, not approved permanent policy. After agreement, implement version selection/late-join deadline and update schema guards as needed. Current month issuance reflects enrolment coverage at confirmation; later withdrawal or schedule changes do not automatically adjust committed obligations, and historical adjustments are outside this slice.

## Tests

Rollback-only SQL tests cover custom 75% and full rate, tampered quote, missing confirmation, duplicate replay, no eligibility, no schedule, mixed version, early due date, future month, foreign tenant/class, owner-only generation, payment staff read, audit count and anonymous grants. Isolated CI passed; hosted JWT/Postman and parallel stress testing pending. Review and merge before development deployment; reconcile actual migration version. No automatic production changes. Next PAY-02.4 balance queries and then integrated HTTP tests.

## Verified deployment — 2026-12-14

PR #40 merged at cc1622b48e0b2b4b17bc1ec60ada936444852d31. Both post-merge CI runs 49212036721 and 49212036722 passed. Applied exact reviewed blob 8210dfdb2292f50bcb9421289fa960d58200e854 as 20261214042932_pay_02_fee_generation; filename reconciled unchanged. Verified public invoker/private definer security modes, authenticated execute and no anonymous execute. Zero obligations and unchanged 12 enrolments and 270 audits across deployment. Existing security advisor findings remain: authenticated GraphQL discoverability for 18 tables (RLS remains active), private registration table no-policy info and leaked password protection warning. No hosted financial writes or production change.
