# PER-03.6 — Guardian and recipient management (deployed to development)

SRS PER-02/PER-03, AUTH-02/03, ATT-05, MSG-02, CARD-04 and DOC-02 sections 5.6/5.7; DOC-05 guardian and recipient operations. This slice configures contacts and permission evidence only; no message queue, provider integration, delivery or accounts for students/guardians. Actual delivery must revalidate current active selection, purpose, permission, contact and institute notification settings before dispatch.

## Data and permissions

- guardians: institute-owned normalized name/phone/email, active flag and timestamps, same-tenant unique composite identity. Shared family phone numbers are allowed.
- student_guardians: composite student/guardian identity, tenant-safe FKs, relationship label, primary flag, active and timestamps. Many-to-many links. At most one active primary guardian per student (implementation default). Unlink soft-deactivates, retains the row and audit history. Relinking is explicit, updates the same row; old relationship label is not reconstructed from the audit (minimized personal data).
- student_notification_recipients: institute/student, purpose, recipient type, optional guardian link, channel, server-derived destination snapshot, permission status and recording actor/time, additional contact verification actor/time, active flag, timestamps. Composite FKs constrain guardian to the same student and institute. One active selection per student/purpose (implementation default). Superseding retains old inactive selection; revocation sets REVOKED and inactive; never hard-delete history. Retention policy for destination snapshots needs approval before production.

Guardian create/update/link/unlink requires ENROLMENT_MANAGE, archive owner-only. Guardian/link SELECT allowed with ENROLMENT_MANAGE or RECIPIENT_MANAGE. Recipient reads/writes require RECIPIENT_MANAGE. Student directory retains ENROLMENT_MANAGE RLS; recipient-only staff need both permissions to browse student directory, though authorized recipient RPCs accept existing same-tenant student IDs. All mutations validate confirmed non-anonymous live session, tenant and current permission after locks. Same institute/member lock ordering as existing APIs; no direct client writes. Private definer RPCs and public invoker wrappers use explicit grants and empty search_path. Audit records actor/tenant/change/IDs and flags, not raw phone/email/destination/name. RLS SELECT policies follow current active-membership model.

## Guardian API

POST /rest/v1/rpc/guardian_operation with publishable key and bearer JWT. Envelope: target_institute_id UUID, operation, payload.

| Operation | Payload |
|---|---|
| CREATE_GUARDIAN | full_name, optional phone, email |
| UPDATE_GUARDIAN | guardian_id, full_name, optional phone/email (full replacement; omitted clears) |
| ARCHIVE_GUARDIAN | guardian_id |
| LINK_GUARDIAN | student_id, guardian_id, optional relationship_label, is_primary boolean (default false) |
| UNLINK_GUARDIAN | student_id, guardian_id |

Returns id (guardian UUID), operation; link/unlink also returns student_id and guardian_id. LINK_GUARDIAN creates or updates/reopens same pair; identical active link replay is no-op; second active primary rejected (23505). Explicit unlink before archive. No guardian login or hard deletes.

## Recipient API

POST /rest/v1/rpc/recipient_operation

```json
{
  "target_institute_id": "<institute-uuid>",
  "operation": "UPSERT_NOTIFICATION_RECIPIENT",
  "payload": {
    "student_id": "<student-uuid>",
    "guardian_id": "<linked-guardian-uuid>",
    "purpose": "ATTENDANCE",
    "recipient_type": "GUARDIAN",
    "channel": "SMS",
    "permission_status": "RECORDED",
    "contact_verified": true
  }
}
```

Purpose PAYMENT, ATTENDANCE, CLASS_CHANGE or CARD. Phase 1 payment/attendance/class-change SMS; card EMAIL or WHATSAPP (manual share only; no automated delivery). Student or guardian allowed except ATTENDANCE requires active linked guardian and RECORDED permission. Student recipient must omit/null guardian_id. All selections require explicit contact_verified true (authorized admin attestation of intended contact, NOT automated OTP/identity verification). Server derives destination from current normalized phone/email; arbitrary destination, actor and timestamps rejected. RECORDED records server actor/time. NOT_REQUIRED is an explicit institute determination for non-attendance only, not legal guidance; no implicit consent. Require verified, permitted contacts under the institute policy; review the legal/consent model before production. Missing contact rejected. No recipient defaults/automatic opt-in. Each successful upsert creates a new version with fresh evidence; retries are not idempotent, refresh after ambiguous failure. One active purpose selection may be replaced; multiple channels per purpose are not supported in this slice.

REVOKE_NOTIFICATION_RECIPIENT payload {"recipient_id":"<uuid>"}, returns id/operation. Active row revoked and retained; repeat inactive revocation no-op (superseded historical row remains historical). Explicitly revoke active selections before changing the source phone/email or unlinking the guardian; prevents silent permission transfer. Before student/guardian archival, resolve all active recipients and active links. Student contact guard extends existing API without changing signatures. Future enrolment and delivery workflows must extend archive safeguards and recheck active consent at dispatch.

REST reads via guardians, student_guardians and student_notification_recipients with institute/student/guardian filters and bounded pagination; GraphQL reads subject to RLS. 22023 invalid/not found/inactive/blocked contact change, 23505 duplicate primary, 42501 unauthorized. No automatic message transmission. Contact verification workflow, formal consent/retention, provider settings, student registration aggregate transaction and directory summaries are future integration work; do not claim PER-02 registration orchestration or MSG-02 delivery log complete.

## Verification and deployment

PR #28 merged first; PR #29 merged at db50a6c, identical tested tree. Both pre/post-merge CI workflows passed. Initial migration connector request failed with no schema or history changes verified; retry of the exact reviewed SQL succeeded. Applied blob 8e90173bfe282b4b0511380c3e83f3bd6079f72f to development Supabase as 20261212072635_per_03_guardian_recipients. Verified all three tables with RLS and no direct client writes, permission-specific SELECT policies, composite tenant-safe foreign keys, unique active primary/recipient indexes, public invoker/private definer RPCs and private helpers with empty search_path and explicit grants, both contact-change guards enabled. Zero guardian/link/recipient rows at deployment; existing counts unchanged (4 students/16 assignments/15 teachers/21 classes/19 sessions/9 rules/138 audits). Authenticated GraphQL discoverability advisor increased from 12 to 15 tables; actual hosted RLS isolation acceptance pending. Other findings unchanged. The tracked migration is authoritative; do not reapply the draft.

SQL rollback regression tests shared guardians, role separation/revocation, tenant checks, permission evidence, blocked changes, archive/link history and prior suites. Hosted 75-request Postman collection at supabase/tests/postman/per-03-guardian-recipients.postman_collection.json: existing synthetic development environment, allowFixtureCreation=YES, guardianRecipientDeploymentConfirmed=YES ONLY after confirmed deployment, one full ordered run, keep variable values off. Creates 3 synthetic students and 3 guardians, 5 recipient versions; revokes, unlinks and archives synthetic records at end. Never send real messages or use real minors' data. Positive delegated staff tests are simulated SQL; hosted positive staff verification and concurrency tests remain pending.
