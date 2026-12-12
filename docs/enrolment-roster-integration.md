# ENR-02.2 — Class roster and student directory integration

## Scope and dependency

SRS v1.1 ENR-01/ENR-02 and AC-02 require separate class enrolments, distinct rosters, effective dates and historical membership. AUTH-02/03 require tenant and permission isolation. This slice implements administrative enrolment reads only; it does not implement attendance, payment eligibility, notifications, capacity enforcement or financial effects of withdrawal. ATT-03, SCH-02 and REP-03 will require their own permission-specific integrations. PR #34 merged at 6d1c7c0; ENR-02.1 deployed and 67 hosted requests user-reported passed. PR #35 merged at 972d33b, identical tested tree; pre/post-merge CI passed (post SQL 48957182146 and repository 48957182141). Applied exact reviewed SQL blob 0bea836a6c520dcae1a5f1dbe148ad88e6399ee4 as 20261212092246_enr_02_roster_integration to development Supabase. Verified all three public security invoker RPCs, stable volatility, empty search_path and authenticated-only execute; six underlying tables retain RLS, no direct authenticated writes or anonymous reads. Existing counts unchanged (6 enrolments/13 students/5 guardians/6 links/9 recipients/18 assignments/16 teachers/24 classes/19 sessions/9 rules/220 audits); advisor findings unchanged. Hosted acceptance pending.

## API conventions

All three endpoints use existing authenticated bearer JWT plus publishable key, SECURITY INVOKER, empty search_path, explicit authenticated EXECUTE and existing table RLS. ENROLMENT_MANAGE required; no new table grants or privileged read path. Current active institute membership is required by existing RLS. Restricted payment/attendance/report-only staff do not receive additional access. 42501 for denied permission/tenant; 22023 for invalid filter, missing same-tenant class/student, oversized page or incomplete history cursor. Malformed typed UUID/date values can be rejected by PostgREST/PostgreSQL before entering the function. Read-only, no writes.

Dates: default as_of is the institute-local current date. Pass explicit as_of for historical/future views and reuse returned date across pages. Coverage is start_date <= as_of and (end_date IS NULL or end_date > as_of), independent of stored status. Future withdrawal remains covered until cutoff; zero-day cancellation has no coverage. Archived class/student records remain visible in historical roster if they had coverage on the selected date. Current names/codes and archive flags are live record fields, not historical snapshots. Page size 1–100, default 50. No snapshot guarantee across pages; refresh after edits and keep filters/date fixed while paging.

## Class roster

POST /rest/v1/rpc/class_roster

```json
{"target_institute_id":"<uuid>","target_class_id":"<uuid>","as_of":"2027-01-05","search_text":"","after_code":null,"page_size":50}
```

Returns class {id,class_code,name,archived}, as_of, items [{enrolment_id,student_id,student_code,full_name,student_active,start_date,end_date,status}], has_more, next_after_code. Case-insensitive literal substring search on name/code; no raw phone/email or recipient details. Sorted by unique student_code; use next_after_code only if has_more. At most one covering period per student/class/date under overlap guard. No total-count field. Not an attendance register or entitlement list.

## Student enrolment history

POST /rest/v1/rpc/student_enrolment_history

```json
{"target_institute_id":"<uuid>","target_student_id":"<uuid>","as_of":"2027-01-05","coverage_filter":"ALL","after_start_date":null,"after_id":null,"page_size":50}
```

Returns student {id,student_code,full_name,active}, as_of, items [{id,class_id,class_code,class_name,class_archived,start_date,end_date,status,coverage}], has_more, next_cursor. Order start_date DESC, id DESC; both cursor fields must be passed together from next_cursor. Coverage categories: CURRENT (covers selected date), UPCOMING (nonempty period begins after date), HISTORICAL (nonempty period ends on/before date), CANCELLED (zero-day), ALL. These are date-derived presentation labels, not changes to stored status. Retain withdrawn/completed history; upcoming withdrawal may still be upcoming or current. No financial or attendance implication.

## Existing student directory

POST /rest/v1/rpc/student_directory: same inputs, old fields and grants preserved; adds response enrolment_as_of and per-item current_class_count/upcoming_class_count. Counts are distinct classes with current coverage or future nonempty periods relative to institute-local today. A class may be counted in both if it has current and separate future periods. Cancelled zero-day periods never count. Recipient fields remain gated by RECIPIENT_MANAGE. See docs/people-integration-handoff.md for existing contract. UI should keep raw enrolment status and date-derived coverage separate.

## Frontend integration

Ruwan can use class_roster for class detail and student_enrolment_history for student detail. Add enrolment counts to student list. Display as-of date and correct institute-local date; show upcoming, historical, cancelled and current coverage independently of terminal status. Paginate using returned cursors; reset on filter/date/institute changes. ENR-02.1 mutation API unchanged; refresh lists after successful changes. No local optimistic success, no service key, no logs containing student PII. Do not infer fees or payment/attendance permissions from enrolment coverage. Actual Flutter changes and device acceptance are separate.

## Verification

Tracked migration supabase/migrations/20261212092246_enr_02_roster_integration.sql; historical draft must not be reapplied. SQL suite tests distinct rosters, keyset cursor ties, search/date boundaries, withdrawn nonempty coverage, zero-day cancellation, archived historical roster, directory counts, cross-tenant IDs, delegated staff and revoked permission, grants and rollback. All earlier suites retained. Hosted 58-request collection at supabase/tests/postman/enr-02-roster-integration.postman_collection.json uses existing synthetic development environment, allowFixtureCreation=YES and rosterDeploymentConfirmed=YES ONLY after confirmed deployment. One full ordered run, keep variable values off; creates three students, three classes and five future periods, cancels all and archives those fixtures on success. Does not modify prior ENR-02.1 fixture retained until 2026-12-19. Positive delegated staff and nonempty archived historical roster tested in isolated SQL only. Development deployment verified after approved merge and green post-merge checks; migration reconciliation PR records the actual version. No production changes.
