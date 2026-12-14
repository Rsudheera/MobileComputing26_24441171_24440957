# MSG-02.2 — Notification history and status API

Candidate migration 20261214145743_msg_02_notification_history.sql. Requires MSG-01.2 and MSG-02.1, merged and CI-verified but not deployed. Explicit owner approval required before any deployment. No edits to earlier migrations or other workstream hooks.

SRS MSG-02/03: separate delivery status from the business operation, display failures, attempt count, template version and provider reference. This slice exposes initial status evidence only; no worker, provider attempt or callback processing. Internal security-invoker projection app_private.notification_delivery_state is the replacement boundary for MSG-03's effective status history; preserve its column contract. No direct client access to view/helper or private tables.

## Read API

POST /rest/v1/rpc/list_notification_history
```json
{"target_institute_id":"<uuid>","from_date":"2026-12-01","to_date_exclusive":"2027-01-01","page_size":50}
```
Optional target_event_type (one of the five existing event types), status_filter (ALL, QUEUED, SENT, DELIVERED, FAILED, SUPPRESSED), target_student_id, target_source_id, paired after_captured_at and after_delivery_id. Date filters refer to immutable capture time, institute-local inclusive/exclusive, maximum 366 days. Page 1–100, descending capture time then ascending delivery UUID. Summary delivery_count and each status count across all filtered matches before pagination, not a unique-event count. Returns institute/timezone/date basis/checked_at, items, has_more and next_cursor. Unknown/foreign student or source filter returns empty without existence disclosure. Cursor is not a multi-page snapshot; refresh when statuses change.

POST /rest/v1/rpc/get_notification_details
```json
{"target_institute_id":"<uuid>","target_delivery_id":"<uuid>"}
```
Both RPCs require live NOTIFICATION_MANAGE (owner implicit), institute lock and active membership/session, public invoker/private definer with empty search_path. No anon access; no service key on client. Invalid filters raise 22023 INVALID_NOTIFICATION_FILTER, unknown detail 22023 NOTIFICATION_NOT_FOUND, unauthorized 42501. Items show event/source/delivery/student IDs, current student name/code, channel, captured recipient type and permission status, masked last four digits only, template/preference versions, event/capture/status timestamps, delivery status, failure code, attempts and provider reference. Detail adds initial status/failure/attempt count, SMS estimate and permission/verification timestamps. No full destination, message body, guardian/recipient IDs, contact permission actors or private snapshot exposed. Provider reference is currently null; future adapters must use opaque references, not contact information. Status SENT/DELIVERED accepted as filters but zero until real status ledger exists; SUPPRESSED is not a failed send. No changes to payment/attendance state or audit on read.

## Testing

CI runs original MSG-02.1 fixture in an open transaction (verified final rollback line removed only in CI pipeline), then MSG-02.2 assertions and rollback, followed by empty baseline check. Tests all captured status counts, combined filters, full cursor walk, unknown/foreign IDs, date bounds, invalid filters, masked evidence, detail, delegated read/revocation, no write or audit changes, private grants. Static delimiter checks, Postman JSON/JS parse checks; Pre-merge and post-merge CI passed.

Collection: [msg-02-notification-history.postman_collection.json](../supabase/tests/postman/msg-02-notification-history.postman_collection.json). Run after all three reviewed MSG migrations are explicitly approved and deployed. Reuse existing development environment: baseUrl https://gbyvposqacszorbagsuy.supabase.co, publishableKey, ownerAEmail/Password, ownerBEmail/Password, staffEmail/Password, ownerAInstituteId, ownerBInstituteId; add msgHistoryDeploymentConfirmed=YES. One ordered iteration; no need to wait for ATT session end. Three distinct accounts and synthetic institutes verified. No new business fixtures; authentication may create auth sessions. Reads last 30 local days, checks both tenants, actual staff permission, anonymous denial, five status filters, invalid date/status/page/cursor, unknown source/detail. Positive detail runs only when a retained notification row exists; empty history expected before integration. No raw credentials/tokens in exports. Populated pagination and recipient evidence covered in SQL, not hosted smoke.

## Next

MSG-03.1 durable queue/attempt lifecycle and delivery revalidation, then bounded retry, audited resend, provider simulation and callback protection. PAY/ATT/SCH producers still wait for reliable queue contract review; REP may use authorized aggregate projection in future, not private contact data. Provider activation and budget approval outstanding. No real SMS, frontend or V2. No deployment in this PR. Local CLI/runtime and current web changelog unavailable; connected Supabase docs consulted. No production changes.

## Verified merge — 2026-12-14

PR #89 merged at 87d2812f10886a705f96dc4382c088826da98891. Pre-merge SQL/repository CI 49316212056 / 49316211690, post-merge 49316550715 / 49316550446 passed. Three MSG migrations remain pending explicit deployment approval (44 repository migrations, 41 hosted). No hosted acceptance yet. See [delivery queue](notification-delivery-queue.md).
