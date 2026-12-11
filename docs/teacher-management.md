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
