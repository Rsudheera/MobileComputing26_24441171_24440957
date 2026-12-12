# PER-03.5 — Student management backend (review candidate)

SRS PER-02/PER-03 and DOC-02 section 5.5 / DOC-05 student operations. This slice covers student records only; guardians, designated recipients, permission evidence and enrolments are subsequent work. Phase 1 does not create student login accounts. No DOB, school or other extra personal data collected.

## Schema
public.students: id UUID, institute_id UUID, student_code, full_name, nullable phone_e164 and email, active, created_at, updated_at. Institute-scoped unique code and (institute_id,id) key for future foreign keys; indexes on name, folded name, phone and folded email. No unique contact constraints. RLS SELECT requires ENROLMENT_MANAGE (implicit for owners); report-only and other staff without this permission cannot read student contacts. No direct authenticated/anonymous table writes.

## Contract
POST /rest/v1/rpc/student_operation with publishable key and valid authenticated bearer JWT.

```json
{"target_institute_id":"<uuid>","operation":"CREATE_STUDENT","payload":{"student_code":"S-001","full_name":"Synthetic Student","phone":"071 234-5678","email":"student@example.invalid"}}
```

CREATE_STUDENT requires student_code and full_name. UPDATE_STUDENT additionally requires student_id and replaces the full form; omitted optional contacts clear to NULL. ARCHIVE_STUDENT takes only student_id, sets active=false, reserves code and retains history. Owner-only archive; replay is safe, no reactivation or hard deletion. No guardian/recipient/enrolment tables yet; future migrations must extend archive and contact-change safeguards before enabling linked workflows.

Create/update requires active owner or staff with ENROLMENT_MANAGE; private definer uses live confirmed non-anonymous session checks, institute then membership then student locks, permission recheck after locks. Public invoker wrapper and private definer use empty search_path and explicit execute grants. Code uppercased and trimmed; name trimmed, max 200; code max 50. Phone normalizes Sri Lankan national, bare 94, + or 00 international format to E.164-shaped string, validates Sri Lankan length; email basic format only, no deliverability/contact verification. Optional empty contact becomes NULL.

```json
{"id":"<uuid>","operation":"CREATE_STUDENT","duplicate_warning":{"possible_duplicate":true,"matching_count":1,"name_match":false,"phone_match":true,"email_match":false}}
```

The warning is advisory and returned after the successful mutation. Same-tenant exact case-folded name or email, or normalized telephone; includes archived records, excludes self, counts distinct matching rows, does not expose matching IDs or contact values. Family numbers, shared emails and matching names allowed. No fuzzy matching, merge or automatic deduplication. Student code uniqueness is enforced; 23505 duplicate code, 22023 invalid/archived/not found, 42501 unauthorized. The frontend should display the warning and refresh the list; do not automatically retry creates. Directory reads use GET /rest/v1/students?institute_id=eq.<uuid>&select=id,student_code,full_name,phone_e164,email,active&order=student_code.asc with bounded pages; GraphQL studentsCollection also uses RLS. Directory-wide warning indicators and guardian summaries are deferred to later integration.

Audit changes transactionally, actor/tenant/action/ID and changed-field/presence flags, no raw personal values. Explicit privacy decisions: owner-only archive, ENROLMENT_MANAGE access to full student record, advisory exact matching and no DOB. Review staff contact scope and retention/consent before production. No production data changes.

## Test and deployment
Depends on PR #26 reconciliation already deployed but not yet merged at branch creation. This branch includes that exact tested head, targets develop for CI; review student-only diff against PR #26 head and merge #26 first, verify current base and CI before merging this PR. No deployment until approved merge and successful post-merge checks. Candidate SQL is supabase/drafts/per-03-student-management.sql; deploy exact reviewed SQL via migration-aware runner, then reconcile assigned version.
Isolated SQL rollback suite covers tenant isolation, shared contacts, exact duplicate signals, owner/staff access, revocation, session denial, validations, history and least privileges. Hosted 41-request collection uses existing synthetic test accounts, allowFixtureCreation=YES and studentManagementDeploymentConfirmed=YES ONLY after verified deployment. One iteration in order, keep variable values off; creates four synthetic student records and archives them on success. Hosted positive ENROLMENT_MANAGE staff testing and actual HTTP acceptance remain pending; SQL tests use simulated claims. No real minors' data, no production/service keys.
