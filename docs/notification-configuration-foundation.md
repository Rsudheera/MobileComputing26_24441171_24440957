# MSG-01.1 — Notification settings and English template foundation

Candidate migration 20261214143000_msg_01_notification_foundation.sql. Pre-merge and post-merge CI passed; deployed to development. Independent of pending ATT-04.5 acceptance (PR #85); no event hooks, worker, dispatch, provider integration or business data backfill. SRS v1.1 sections 4–5, 8–10: INS-03 owner-managed sender configuration/preferences, PER-02 designated recipients, MSG-01 English payment/class-change/optional attendance templates, MSG-04 English-only phase and pending provider/budget, ATT-05 optional parent check-in/absence, PAY-05 confirmation receipt/amount/class-period/date. MSG-02 and MSG-03 event storage, retry, deduplication and provider status are separate tasks.

## System templates

Private immutable catalog app_private.notification_templates keyed by event_type and version (positive integer), SMS/en, required_fields and body. Version 1 seeds:
- PAYMENT_CONFIRMED: institute_name, receipt_number, amount_lkr, class_period_summary, payment_date. Class/period summary must include all allocations of one receipt when rendered; do not incorrectly imply payment of a single class.
- SESSION_CANCELLED: institute_name, class_name, old_schedule.
- SESSION_RESCHEDULED: institute_name, class_name, old_schedule, new_schedule.
- ATTENDANCE_PRESENT: institute_name, student_name, class_name, session_date, check_in_time. Wording is check-in, not proof of a completed lesson.
- ATTENDANCE_ABSENT: institute_name, student_name, class_name, session_date. Only after confirmed finalization when integrated.

Placeholders use double curly braces and exact required names. Trigger rejects missing/unknown/malformed fields. English seed text; printable ASCII and 480-character template storage bound are proposed technical limits, not a guarantee of English semantics or provider SMS segments. Renderer, length/encoding validation for substituted values, and admin custom-template version management follow separately. Catalog immutable; future reviewed migrations append versions, no rewrite. RLS enabled with no direct client grants. No real contacts, secrets or messages seeded.

## Preferences

Existing institutes.notification_preferences JSON object is canonical; reserve sms_v1 namespace with version, attendance_present_enabled, attendance_absent_enabled and requested_sms_sender. Preserve unrelated keys. Read-only development inspection found four institutes, all empty preference objects. Migration does not initialize per-institute records. System default version 0, both optional attendance flags false, sender null. Payment and class-change SMS are core feature intents (true), not active delivery. All configurations return delivery_activation NOT_CONFIGURED and provider_ready false; no enable-delivery setting. Attendance flags independent. Requested sender is only a proposed label (trimmed 1–11 ASCII letters/digits/spaces starting with letter, blank clears), not a verified sender identity or provider credential. Provider-specific approval and validation deferred. Owner-only preference changes use existing INSTITUTE_SETTINGS permission and live membership/session recheck. NOTIFICATION_MANAGE permits scoped configuration read but not institute settings mutation. No direct client preference column access; no new table grants.

POST /rest/v1/rpc/get_notification_configuration
```json
{"target_institute_id":"<uuid>"}
```
Returns institute_id, preferences (version, two attendance flags, requested_sms_sender, payment_sms_enabled:true, class_change_sms_enabled:true, delivery_activation:NOT_CONFIGURED, language_code:en), templates (latest per event_type, version, SMS/en, body, required_fields), can_edit_preferences, provider_ready:false.

POST /rest/v1/rpc/set_notification_preferences
```json
{"target_institute_id":"<uuid>","expected_version":0,"attendance_present_enabled":true,"attendance_absent_enabled":false,"requested_sms_sender":null}
```
Authenticated user JWT + publishable key. Public invoker wrappers, private definer empty search_path and shared institute lock. UPDATED creates next version of settings in canonical object and SET_NOTIFICATION_PREFERENCES audit (institute ID, actor, before/after safe configuration). NO_CHANGE writes nothing; VERSION_CHANGED returns current configuration and requires fresh review. Invalid input raises 22023 INVALID_NOTIFICATION_PREFERENCES. Unauthorized 42501. On uncertain network outcome, refresh config and compare desired state; no idempotency key needed for this versioned setter. Any audit failure rolls back preference write. No template editing API or send action in this slice.

## Verification and remaining tasks

Rollback regression covers defaults, catalog fields, invalid/malformed placeholders, immutable catalog, invalid preference shape, owner authorization, authorized staff read versus write, cross-tenant isolation, direct-access denial, invalid inputs, stale/no-op updates, precise forced audit failure, preserved unrelated preference keys, audit snapshots and permission revocation. Two successful settings writes and two audits only in isolated SQL fixture; all rollback. Baseline postconditions verify five seed templates and no fixture data. Static delimiter validation: seven migration function bodies, eight test blocks. Pre-merge and post-merge SQL CI passed; local Supabase CLI unavailable and current changelog cannot be fetched (web disabled); connected docs consulted. No hosted schema or business writes. New migration must be deployed only after review and verified CI.

Next proposed MSG-01.2: safe rendering and authorized tenant-specific template version management (if approved), preview with synthetic values and locale/segment validation. MSG-02: notification event/recipient permission/template snapshot/status storage. MSG-03: transactional outbox/delivery worker, retry, deduplication, callback/resend safeguards and simulated provider. PAY-05/SCH-02/ATT-05 event hooks only after foundation and ATT-04.5 acceptance, with recipient revalidation and provider/budget approval before actual sending. Card email/WhatsApp delivery separate; birthdays, additional languages and advance reminders excluded. Keep ATT-04.5 expected audit baseline unchanged; no hosted preference writes against its retained institutes before acceptance. No production, external tracker or SRS edits.

## Verified development deployment — 2026-12-14

PR #86 merged at a5f4a7ffbbad47562f6003b19d4ea44d616549a9. Pre-merge repository/SQL CI 49309905463 / 49309905969 and post-merge 49310399956 / 49310399910 passed. Exact reviewed blob 024db6fa847348ad67060651276a66330a7bdbad deployed as 20261214143637_msg_01_notification_foundation; filename reconciled unchanged. Five immutable SMS/en templates, zero nonempty institute preferences, two Present, zero closures/corrections, seven payments/eight allocations, LKR 14400 and 411 audits unchanged. RLS enabled, authenticated config RPC granted, anonymous and direct catalog access denied. Security advisors: six private RLS-without-policy informational findings (one new), 20 authenticated GraphQL table exposures and leaked-password protection disabled (unchanged). PR #85 still open and acceptance pending; no event hooks or hosted preference/business writes. See [template rendering](notification-template-rendering.md).
