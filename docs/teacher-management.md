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

The teacher schema and reviewed RPC are deployed to development. Teacher operations migration 20261211170327_per_03_teacher_operations was applied after PR #18 merged. Public/private functions, execute grants, owner-only RLS and absence of direct client writes were verified; existing record counts and advisor findings were unchanged. The tracked migration is authoritative; retain the draft for reference, do not reapply it. The developer reported all 41 hosted Postman requests passed; PR #19 reconciliation merged. It follows the existing class-operation transport convention and DOC-05 createTeacher/updateTeacher/archiveTeacher, without changing existing table grants or teacher-only contact policy.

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
- Limits and full replacement, strict key policy and audit minimization are implementation decisions, not SRS acceptance targets. Parallel stress tests remain pending; developer reported live JWT and GraphQL collection passed. Both pre-merge and post-merge CI passed; the reviewed SQL has been applied and the returned migration version is reconciled by this change. Run supabase/tests/postman/per-03-teacher-operations.postman_collection.json only after deployment; 41 requests, one iteration, synthetic development environment with allowFixtureCreation=YES, keep variable values off, archive all three synthetic teachers at end. On failure stop and inspect; never delete history. Existing mobile files unchanged.

## PER-03.3 — Teacher-to-class assignments (deployed to development)

SRS CLS-01 and ENR-02 require many teachers to many classes with effective-dated history. DOC-02 section 5.9 defines class_teacher_assignments and prevents overlapping periods for a given teacher/class; DOC-05 defines assignTeacher/removeTeacherAssignment. The deployed migration adds the seven ERD fields (id, institute_id, class_id, teacher_id, effective_from, effective_to, created_at), tenant-safe composite foreign keys, class/teacher lookup indexes, owner-only RLS reads and no client writes. The same lock order as class and teacher operations is used, with a class-row overlap trigger; no new extension required. Privileged writers must respect the institute lock and archive rules.

POST /rest/v1/rpc/teacher_assignment_operation using the existing publishable key and owner Bearer JWT.

```json
{
  "target_institute_id": "<institute-uuid>",
  "operation": "ASSIGN_TEACHER",
  "payload": {
    "class_id": "<class-uuid>",
    "teacher_id": "<teacher-uuid>",
    "effective_from": "2027-01-01",
    "effective_to": null
  }
}
```

Returns {"id":"<assignment-uuid>","operation":"ASSIGN_TEACHER"}.

```json
{
  "target_institute_id": "<institute-uuid>",
  "operation": "REMOVE_TEACHER_ASSIGNMENT",
  "payload": {
    "assignment_id": "<assignment-uuid>",
    "effective_to": "2027-02-01"
  }
}
```

Returns the assignment ID and REMOVE_TEACHER_ASSIGNMENT operation. No row deletion.

- Date-only institute-local half-open periods [effective_from,effective_to), null end means open-ended. New assignments must start today or later, end strictly after start if supplied; no overlapping duplicate pair periods. Adjacent periods and multiple teachers/classes supported. Active teacher and nonarchived class required. Owner may shorten an existing period, never extend or retroactively rewrite an ended period; identical removal replay returns without another audit. To cancel a future assignment before it starts, set end equal to start (zero-day retained row); same-day assignment ended today also has zero effective days. Do not count zero-length rows as active. These date/cancellation rules are explicit implementation defaults.
- Archive teacher and archive class now reject when a nonempty assignment is current or future, including open-ended periods. End assignments first; keep all history. Existing scheduled-session class archive guard remains. Existing public RPC signatures unchanged; teacher/class private bodies replaced only to add archive guard.
- Assign/end and audit write atomic. Actor, action, assignment ID and before/after assignment metadata captured without teacher contact details. Same tenant active owner and confirmed live session required. Unauthorized 42501, invalid/not found/archived/invalid dates 22023, overlapping assignment 23P01. No auto-retry of create; repeat identical end safe.
- Owner directory: GET /rest/v1/class_teacher_assignments?class_id=eq.<uuid>&select=id,class_id,teacher_id,effective_from,effective_to&order=effective_from.asc ; alternatively filter teacher_id and institute_id, then read teacher/class details. To determine effective membership on date D, use effective_from <= D and (effective_to is null or effective_to > D). The read exposes historical and cancelled rows as well; bounded pagination and stable ID tie-breaker recommended. GraphQL collection tested in hosted collection, not SQL CI.
- Teacher time conflict detection (CLS-03) across separate classes/timetable/session operations is PER-03.4, not covered by assignment overlap prevention. Do not claim schedule conflicts are prevented yet. No teacher login, staff projection, card generation, attendance/fee changes, or frontend edits. Concurrency stress testing and actual hosted JWT/REST/GraphQL acceptance pending.
- CI runs all previous SQL suites plus rollback-only assignment regression. PR #20 merged and both pre/post-merge CI workflows passed. The exact reviewed draft was applied via the migration-aware development runner as 20261211172728_per_03_teacher_assignments. The tracked migration is authoritative; retain draft for reference, do not reapply. Verified table, constraints/indexes, trigger, owner-only RLS, execute grants, no direct client writes, class and teacher archive guards, and zero assignments at deployment. Existing teacher/class/session/audit counts remained 6/11/12/52. The premature HTTP run left three active synthetic ASG-prefixed classes and three teachers without assignments; retain them pending explicit archive via normal owner RPC. Advisor GraphQL discoverability now covers 11 tables (previously 10); actual JWT/GraphQL isolation remains to be tested. Other warnings unchanged. Developer reported all 54 hosted Postman requests passed; PR #21 reconciliation merged. Run the 54-request Postman collection supabase/tests/postman/per-03-teacher-assignments.postman_collection.json only after deployment, full sequence once, existing synthetic environment, allowFixtureCreation=YES, keep variable values off, same institute-local calendar day. Creates three synthetic classes/teachers and five assignments; ends assignments and archives all synthetic records on successful run. Stop on failure; do not hard-delete.

## PER-03.4 — Teacher scheduling conflict detection (deployed to development)

SRS CLS-03 requires teacher and venue time conflict detection and an authorised, reasoned override if the institute permits overlaps. This slice is the strict teacher-conflict prevention part; no overlap override is enabled, and existing class/venue conflict checks remain unchanged. Do not claim the configurable override portion of CLS-03 is complete.

No public RPC signature or payload change: existing class_operation (SET_SCHEDULE, CREATE_SESSION, RESCHEDULE_SESSION, GENERATE_SESSIONS) and teacher_assignment_operation (ASSIGN_TEACHER) automatically validate through new private AFTER INSERT calendar guards. Supported end/close/cancel operations only narrow periods or release time. Private invoker functions use empty search_path, with no client EXECUTE grants. Normal trusted RPCs serialize by institute. No additional public table or direct write grant; two partial calendar lookup indexes added. Privileged future writers must obey this lock order and extend checks before introducing in-place time changes or expanding assignments.

- Dated vs dated: shared teacher with effective assignment on each session's institute-local session_date, live SCHEDULED/COMPLETED sessions, elapsed times ignored, compare actual timestamptz intervals. CANCELLED/RESCHEDULED predecessors do not reserve their old slots.
- Weekly vs weekly: intersect both effective assignment intervals and both active rule intervals from local today; require actual common weekday occurrence, not merely intersecting date ranges, and overlapping wall-clock times. Back-to-back lessons, independent teachers, nonoverlapping dates and zero-day cancelled assignments allowed. Weekly planning conflicts are conservative; individual cancellations do not alter recurring rules.
- Weekly vs dated: compare the applicable rule occurrence converted in the institute timezone against the dated session. If any exact class/start occurrence has already been materialized (including cancellation or rescheduling), the dated calendar is authoritative for that occurrence; existing live replacement checked independently. DST gaps which do not round-trip are not valid occurrences; existing generation validation retained. Ambiguous repeated wall times use existing PostgreSQL conversion behavior; cross-timezone staff/teacher identity across institutes is intentionally not inferred.
- Assignment inserts validate both calendars, so assigning a teacher later cannot silently create a conflict. New schedule inserts validate planned/dated conflicts; closing old version rolls back on rejection. New dated session inserts validate actual/planned conflicts; failed reschedule rolls back predecessor and history. Recurring generation checks each generated row, with entire batch rolled back on a conflict. No historical record rewrite and no public client bypass.
- Conflict errors: PostgreSQL 23P01 and detail TEACHER_SESSION_CONFLICT, TEACHER_TIMETABLE_CONFLICT, or TEACHER_CALENDAR_CONFLICT. PostgREST returns the detail in details. Display meaningful conflict message; existing class/venue conflicts can still use generic 23P01. No IDs or personal contact information returned; use authorised class/assignment calendar reads for further details. No override reason payload yet.
- No bulk retrospective repair: hosted baseline verified 5 assignment rows, all zero-day ended, 12 sessions and 6 rules. Future legacy conflict resolution, concurrent stress/load tests, configurable owner-only reasoned override, teacher/staff directory projection, mobile UI, and student/guardian features remain separate. Existing business records are not modified by this candidate.
- CI-only regression covers effective weekday, distinct venues/teachers, boundary adjacency, assignment after schedule/session, mixed planned/dated conflicts, rollback of failed timetable replacement/reschedule, cancelled/rescheduled slot reuse, and atomic recurring generation rejection against a legacy synthetic conflict. Legacy fixture is seeded with only the new session trigger temporarily disabled in isolated cls02_ci rollback transaction, immediately re-enabled before assertions; never run this test on hosted databases. Previous suites remain in CI.
- PR #22 merged at a749c88, exact tested tree; both pre/post-merge CI passed. Latest develop 0e28d95 adds mobile teacher management/assignment/class integration changes; both latest CI workflows passed and reviewed backend SQL blob unchanged. Applied exact SQL to development Supabase as 20261212032342_per_03_teacher_scheduling_conflicts. Verified three enabled insert triggers, both private invoker functions with empty search_path and no anonymous/authenticated execute, both indexes; counts before/after unchanged (11 assignments, 13 teachers, 17 classes, 13 sessions, 6 rules, 92 audits). Predeployment read-only scan found zero dated/weekly/mixed conflicts; four nonempty assignments existed. Existing advisor findings unchanged. The tracked migration is authoritative; do not reapply the draft. Import the 56-request collection supabase/tests/postman/per-03-teacher-scheduling-conflicts.postman_collection.json. Existing synthetic development environment and allowFixtureCreation=YES, plus NEW environment variable teacherConflictDeploymentConfirmed=YES only after deployment confirmation. The explicit opt-in prevents accidental premature fixture creation if unset. One iteration full sequence, keep variable values off, future Asia/Colombo dates. Cancels synthetic sessions, ends assignments and archives four classes and two teachers on success. Do not run against production or hard-delete on failure. Actual hosted HTTP tests pending.
