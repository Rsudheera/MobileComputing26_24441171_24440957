# MSG-02.1 — Private notification event storage and producer contract

Candidate migration 20261214144631_msg_02_notification_event_storage.sql, branch feature/msg-02.1-event-storage. Requires MSG-01.2 renderer (20261214144000_msg_01_template_rendering.sql), currently merged and CI-verified but not deployed. No hosted writes or deployment without explicit owner approval. Deploy prerequisites in dependency order, coordinate shared migration history. Do not rename or edit previously deployed migrations. Before deployment recheck develop, open PRs, timestamps and migration parity. SRS 10 MSG-01/02/03, PAY-05, SCH-02/03, ATT-05, AC-03/05/07/08/09 govern this slice.

## Shared internal interface (PAY, ATT, SCH)

```sql
select app_private.capture_notification_event(
  target_institute_id := <uuid>,
  target_event_type := <supported event>,
  target_source_id := <existing business record uuid>
);
```

Only trusted backend SQL producers, under the existing institute lock, may call this security-invoker function. No authenticated/anon execute, no public REST/RPC entry point, no arbitrary message body, destination, recipient IDs or field values from clients. It acquires the institute lock, validates exact tenant/source/type, and derives actor, timestamp, template, preference and message fields from current committed-source records. Return CAPTURED or EXISTING, event_id, event_type, source_id, created, delivery_activation NOT_CONFIGURED, summary counts target_count/queued_count/failed_count/suppressed_count. No raw body/contact/permission data in response.

| Producer | Event | source_id | Scope |
|---|---|---|---|
| PAY | PAYMENT_CONFIRMED | payment_transactions.id | One student and all fully materialized receipt allocations. Call only after transaction and allocations exist. |
| ATT | ATTENDANCE_PRESENT | app_private.attendance_records.id | Original Present on held/scheduled session; check-in, not proof of continuous presence. |
| ATT | ATTENDANCE_ABSENT | app_private.attendance_records.id | Original Absent only with protected completed session closure and matching finalization time. |
| SCH | SESSION_CANCELLED | session_change_history.id | Old-session date-effective enrolments. |
| SCH | SESSION_RESCHEDULED | session_change_history.id | Separate event for each saved change, old/new schedule. |

Integration hooks remain owned by respective workstreams; do not add them before the MSG-03 reliable producer/queue contract and cross-module review. Capture immediately in the source transaction after the authoritative source and allocation/roster state exist, or use a durable post-commit producer preserving the event-time roster/contact snapshot. External delivery may only start after commit; no external I/O occurs here. Expected rendering/recipient failures become recorded failed intents, not exceptions. Unexpected infrastructure/storage failures still raise; do not simply swallow and lose events, and do not make external delivery failure roll back financial/attendance/schedule operations. Recovery/outbox failure semantics and idempotent producer integration must be tested before rollout. Never replay old business history as a new messaging campaign. Each source is unique by institute/event type/source ID. Replay returns the same original event and target counts, even after preferences/recipients change. Schedule roster is frozen from old-session date-effective enrolments at capture, not reconstructed as-of history; subsequent changes have distinct history IDs. Attendance corrections are not new SMS triggers in this phase.

## Storage

Private RLS tables app_private.notification_events and app_private.notification_deliveries. Event immutable source evidence, tenant, actor, source timestamp, capture timestamp, template and preference versions, feature enabled flag and requested sender. Typed payment/attendance/change source links; source tenant/type checked. Delivery one student/channel per event and unique selected recipient/channel per event. Recipient snapshot contains designated ID, type, guardian ID, purpose, recorded permission and verification timestamps/actors; exact destination and rendered body/encoding metadata stored only privately. Composite tenant references and insert scope guard prevent cross-tenant or mismatched recipients. No direct grants, updates, deletes or truncates. Snapshot remains unchanged after consent/contact changes.

Initial statuses:
- QUEUED: eligible SMS intent, rendered with template version. No provider request yet, zero attempts, null provider reference.
- FAILED: missing designated recipient, invalid contact/permission or invalid rendering; never silently discard. No message body or encoding metadata. Render failure may retain verified recipient evidence.
- SUPPRESSED: optional attendance preference disabled at capture, no recipient selection or body. Not a provider failure and not a send.

Core payment and class change enabled intent, optional attendance independently controlled. Require selected active SMS recipient for correct purpose, active student and current matching phone; guardian must be active and linked, attendance requires RECORDED permission. Missing/revoked consent never falls back to another contact. No actual delivery enabled. Shared family phones are permitted; distinct student/purpose recipient selections are not collapsed by phone number. Future worker must revalidate permission, active selection, destination, institute, applicable preferences, latest authoritative session/attendance state before delivery; do not automatically reroute captured messages. Privacy retention and provider validation required before production.

MSG-02.2 next: tenant-scoped authorized history/status projection, redacted contact metadata; MSG-03 append-only attempt and provider status events (queued/sent/delivered/failed, distinct sent/delivered), bounded retry, dedup callbacks, explicit audited manual resend and simulated provider. Initial delivery evidence immutable; later lifecycle is separate rather than overwriting it. Provider credentials and provider/budget still pending. CARD email/WhatsApp handled by CARD workstream with separate approved channel interface; not part of this SMS capture. REP should consume future authorized aggregate/read interface, not private contacts.

## Tests and release

SQL rollback regression uses a pinned synthetic fixture adapted from ATT-04.2 for existing authoritative sources; tests payment capture, revoked recipient replay, missing recipient, suppressed attendance and replay, permitted guardian Present/Absent, cancellation/reschedule, render failure, wrong tenant/type, V2 exclusion, zero attempts, immutability, RLS and no client access. CI adds only MSG steps to common workflow; shared workflow must be reconciled with parallel PRs, never overwrite their steps. No production hooks, hosted business writes, actual SMS, frontend or V2. No Postman applicable yet: internal trusted capture deliberately has no public endpoint; add collections at read/status RPC and integration stages. Pre-merge and post-merge CI passed. Local SQL runtime/CLI and current changelog unavailable; existing schema and connected Supabase docs consulted. Exact source/recipient contract is a proposed integration boundary, not completed producer integration.

## Verified merge — 2026-12-14

PR #88 merged at caf89262e338068e21eba34ce57f043e8bc4c6e2. Pre-merge SQL/repository CI 49314287127 / 49314287778 and post-merge SQL/repository CI 49314777124 / 49314776978 passed. MSG-01.2 and MSG-02.1 migrations remain undeployed pending explicit owner approval; 43 repository migrations, 41 hosted. No producer hooks or sends. See [notification history](notification-history.md).
