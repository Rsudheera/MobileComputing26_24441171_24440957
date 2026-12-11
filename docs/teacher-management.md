# PER-03.1 — Teacher database foundation

Status: deployed to hosted development as migration 20261211163731_per_03_teacher_schema after PR #16 merged. This is the teacher-only schema slice of tracker PER-03 (teacher/student backend), aligned to SRS PER-01/PER-03, CLS-01, ENR-02, AC-01/AC-02; DOC-02 section 5.4 (teachers), section 5.9 (future class_teacher_assignments), and DOC-05 teacher directory/mutation contract.

## Schema

`public.teachers` is institute-owned; a teacher is a record, not an Auth account or institute membership.

| Column | Type / rules |
| --- | --- |
| id | UUID primary key, generated |
| institute_id | Required UUID, references institutes, ON DELETE RESTRICT |
| teacher_code | Required trimmed uppercase text, 1–50 chars, unique within institute |
| full_name | Required trimmed text, 1–200 chars |
| phone_e164 | Optional international phone string, + followed by 8–15 digits, first digit nonzero |
| email | Optional trimmed text, basic email shape, max 254 chars |
| subjects | Optional 1-D text array, up to 30 trimmed nonblank labels, each 1–120 chars |
| active | Required boolean, default true |
| created_at / updated_at | Required timestamptz, default now(), updated_at >= created_at |

Unique (institute_id,id) enables future tenant-safe composite assignment foreign keys; index (institute_id,active) supports directory filtering. Codes can repeat across institutes; phone and email are not unique. Inactive teachers remain stored. Contacts are not verified simply because their format passes. Future PER-03.2 must normalize local telephone input, validate dates/contacts, update updated_at, and audit trusted mutations; this schema rejects noncanonical stored phone values rather than converting them. Email validation is a basic syntax check, not full RFC validation or deliverability verification.

## Authorization

- RLS enabled. Full directory SELECT is limited to an active OWNER_ADMIN of the row's active institute via the existing app_private.is_owner_admin helper (including non-anonymous identity and active membership checks).
- No anonymous SELECT, no direct client INSERT/UPDATE/DELETE or other table privileges. No teacher Auth identity or login. The private immutable subject-check helper is security invoker with an empty search_path and no anon/authenticated EXECUTE grant.
- Owner-only reads are a conservative initial design decision because the table contains contact information. A separately reviewed limited staff projection (e.g., teacher names for class schedules) can be introduced later if needed. No new permission code introduced.
- Code length, name length, optional subject list bounds and contact-format constraints are implementation defaults consistent with the ERD, not SRS numeric targets. Do not hard-delete teachers; archive via active=false in the future audited API. No class/teacher assignments, teacher conflict detection, payroll, commission, student/guardian schema, or login included.

## Verification and deployment

CI applies all tracked application migrations and the tracked teacher migration into disposable PostgreSQL 17, then executes the existing class/recurrence regressions and the new rollback-only teacher test. The teacher test is guarded to cls02_ci, uses synthetic auth rows and institutes inside a transaction, checks same-institute uniqueness, cross-institute reuse, validation, nullable contacts, shared phones, reciprocal owner isolation, staff/nonmember/suspended/deactivated/anonymous rejection, no direct writes, RLS and rollback. It does not authenticate real JWTs or verify Supabase's GraphQL exposure.

The reviewed candidate was applied using the migration-aware development runner. History, columns, constraints, indexes, RLS policy, grants and empty teacher table were verified. Existing class/session/audit counts were unchanged. The authenticated GraphQL schema discoverability advisor now includes teachers (10 affected tables versus 9 before); this is expected from the SELECT grant, not evidence of unauthorized row access. Actual hosted JWT/GraphQL verification remains pending. The tracked migration is authoritative; retain the draft for reference, do not reapply it. Do not modify prior migrations. Actual hosted read tests and teacher API writes are later acceptance steps. No need to change current MOB-06–09 mobile code.

## PER-03.2 — Teacher management API (deployed to development)

The teacher schema and reviewed RPC are deployed to development. Teacher operations migration 20261211170327_per_03_teacher_operations was applied after PR #18 merged. Public/private functions, execute grants, owner-only RLS and absence of direct client writes were verified; existing record counts and advisor findings were unchanged. The tracked migration is authoritative; retain the draft for reference, do not reapply it. Actual hosted Postman acceptance remains pending. It follows the existing class-operation transport convention and DOC-05 createTeacher/updateTeacher/archiveTeacher, without changing existing table grants or teacher-only contact policy.

POST /rest/v1/rpc/teacher_operation with the publishable apikey and live authenticated Bearer JWT.

```json
{
  "target_institute_id": "<institute-uuid>",
  "operation": "CREATE_TEACHER",
  "payload": {
    "teacher_code": "T-001",
    "full_name": "Synthetic Teacher",
    "phone": "071 234-5678",
    "email": "teacher@example.invalid",
    "subjects": ["Mathematics", "Science"]
  }
}
```

Returns {"id":"<teacher-uuid>","operation":"CREATE_TEACHER"}.

- CREATE_TEACHER accepts required teacher_code and full_name; phone, email, subjects optional. Code trimmed/uppercased, name trimmed. Empty optional phone/email -> NULL. Subjects are trimmed strings, up to 30, max 120 characters each; null/omitted -> NULL, [] remains empty.
- UPDATE_TEACHER additionally requires teacher_id; full replacement, omitted optional fields clear to NULL. No client-supplied actor/institute/active/status field is accepted inside payload. Reject unknown keys and nonstring scalar fields.
- ARCHIVE_TEACHER accepts only teacher_id, sets active=false, preserves the record and reserved code; repeated archive succeeds without extra audit; archived teacher edits and implicit reactivation are rejected. No hard delete. PER-03.3 must add a same-lock guard against archive while current/future assignments exist, and enforce active teacher on assignment.
- Phone input accepts Sri Lankan national 0 + 9 digits, bare 94 + 9 digits, + international or 00-prefixed international, with spaces, parentheses, dots and hyphens removed. Stores phone_e164; Sri Lanka requires +94 followed by 9 digits (nonzero first). International validation is shape-only, not verified numbering-plan allocation or ownership; extensions rejected. Optional emails receive basic syntax validation and trimming, not deliverability verification. Shared contact values allowed; no contact-based uniqueness.
- Active confirmed non-anonymous owner and live session required. Institute then membership then teacher locked; tenant scope always enforced. Public SECURITY INVOKER wrapper delegates to private SECURITY DEFINER function with empty search_path. No anon execute or direct table write permissions; existing full directory owner-only RLS retained.
- Create/update/archive mutation and audit commit together. Audit actor, institute, teacher ID, action/time plus changed-field booleans and active/contact presence flags; raw teacher names/phones/emails/subjects are not copied into audit snapshots. This is not full historical value reconstruction.
- Errors follow existing transport: 42501 unauthorized, 22023 validation/not found/archived, 23505 duplicate teacher code. Other backend errors remain possible. No final DOC-05 standard envelope/idempotency ledger yet. Refresh after write attempt, do not automatically retry create/update; archive replay is safe.
- Owner directory reads: GET /rest/v1/teachers?institute_id=eq.<uuid>&select=id,institute_id,teacher_code,full_name,phone_e164,email,subjects,active,created_at,updated_at&order=teacher_code.asc with authenticated token. Filter active as needed; choose a bounded page size and cursor by teacher_code. GraphQL teacher collection also subject to RLS; Postman verifies teachersCollection with UUID filter. Staff contact projection, assignment summaries, student/guardian data remain separate tasks. No login/payroll.
- Limits and full replacement, strict key policy and audit minimization are implementation decisions, not SRS acceptance targets. Parallel stress tests, live JWT and GraphQL checks remain pending. Both pre-merge and post-merge CI passed; the reviewed SQL has been applied and the returned migration version is reconciled by this change. Run supabase/tests/postman/per-03-teacher-operations.postman_collection.json only after deployment; 41 requests, one iteration, synthetic development environment with allowFixtureCreation=YES, keep variable values off, archive all three synthetic teachers at end. On failure stop and inspect; never delete history. Existing mobile files unchanged.
