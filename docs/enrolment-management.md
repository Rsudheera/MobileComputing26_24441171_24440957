# ENR-02.1 — Enrolment lifecycle backend (review candidate)

## Scope and baseline

SRS v1.1 ENR-01, ENR-02, AUTH-02/03, NFR-02 and AC-02; DOC-02 section 5.13 and DOC-05 createEnrolment/withdrawEnrolment. Separate effective-dated student-to-class enrolments, multiple classes per student, distinct rosters, overlapping duplicate prevention, Active/Withdrawn/Completed status, history preservation and archive guards. No student/teacher accounts. This implements core lifecycle; roster/search API and frontend handoff may be extended in subsequent ENR work. Fee obligations, payments, cards, attendance and notifications are not implemented here; no fee generation or adjustment is performed. Future PAY-02 must use enrolment coverage and the agreed withdrawal policy; existing obligations/payments/attendance must not be deleted or silently rewritten. No capacity enforcement or historical import/correction workflow in this slice.

Depends on tested PR #32 head 9086396 (people integration reconciliation already deployed; 42 hosted requests user-reported passed). Merge #32 first and verify five-file enrolment-only diff/current CI. Draft targets develop to run CI. No automatic merge or hosted deployment.

## Data model

public.enrolments: id UUID PK, institute_id, student_id, class_id, start_date, optional end_date, status ACTIVE/WITHDRAWN/COMPLETED, created_by_membership_id, created_at, updated_at. Composite tenant-safe foreign keys to students, classes and memberships; unique (institute_id,id); indexes for class and student coverage queries. No direct client writes or hard delete; RLS SELECT requires ENROLMENT_MANAGE, as do all mutations. Owners have permission implicitly. Other operational permissions do not yet expose enrolment rows; payment/attendance/reporting slices will use appropriate restricted projections and trusted APIs.

Date intervals are half-open [start_date,end_date): start inclusive, end exclusive; null end is unbounded. Use institute-local date, not device UTC date. A membership covers date D iff start_date <= D AND (end_date IS NULL OR end_date > D). This applies even to a withdrawn or completed row for historical coverage; status alone is NOT a roster/fee filter. A scheduled withdrawal records WITHDRAWN immediately but membership remains effective until end_date. Expired planned ACTIVE rows have no current coverage; completion is explicit, not a background job. Zero-day future cancellation (WITHDRAWN, end_date=start_date) has no coverage. An overlapping period for the same student/class is rejected even when a prior record has terminal status; adjacent periods and different classes are permitted. Student/class identity and start immutable; end never extended, closed rows immutable. Institute/member locks and class-row serialization in trusted RPCs, overlap guard for trusted writes, audit in same transaction. No multi-session concurrency stress testing. Future privileged writers must follow same lock protocol and validate archive/contact/financial rules.

## API

POST /rest/v1/rpc/enrolment_operation, publishable key + authenticated bearer JWT. Envelope target_institute_id, operation, payload. ENROLMENT_MANAGE and live confirmed nonanonymous session required; recheck permission after locks, tenant-specific identifiers. Client must not supply actor or status.

```json
{"target_institute_id":"<uuid>","operation":"CREATE_ENROLMENT","payload":{"student_id":"<uuid>","class_id":"<uuid>","start_date":"2027-01-01","end_date":null}}
```

Create uses ACTIVE, active student and nonarchived class, start today or future, optional end strictly after start. No backdated creation. Date strings YYYY-MM-DD. Capacity is metadata only. No automatic retries; duplicate overlap is a business rejection, not an idempotency response.

```json
{"target_institute_id":"<uuid>","operation":"WITHDRAW_ENROLMENT","payload":{"enrolment_id":"<uuid>","end_date":"2027-01-15"}}
```

WITHDRAW_ENROLMENT requires explicit end_date on/after start and today, cannot extend original planned end; equal to start cancels a not-yet-effective period (or same-day start). A previously elapsed planned end can be closed unchanged. COMPLETE_ENROLMENT same fields, requires nonempty coverage and end today or past; past end only if it matches original planned end. Identical terminal operation replay returns same id without extra audit; other changes to terminal rows rejected. Re-enrol after prior cutoff by creating a new record; no reopening historical rows. These prospective-only rules, half-open dates and terminal-status behavior are implementation decisions. Future financial/attendance integration must additionally protect committed obligations/registers and decide withdrawal/cancellation correction policy before live use.

Response {"id":"<uuid>","operation":"CREATE_ENROLMENT","status":"ACTIVE","end_date":null}. Errors 23P01 with details ENROLMENT_PERIOD_CONFLICT for overlap, 22023 invalid date/state/foreign ID/blocked archive, 42501 permission/session. No separate create idempotency key. Refresh after ambiguous write. Audits store IDs, dates, status before/after, actor, institute and timestamp; no raw contact data.

## Read and archive integration

REST and GraphQL enrolmentsCollection read with RLS. For enrolment history filter institute and class_id or student_id; use bounded pages sorted by id or start_date,id. For date-specific class roster use institute_id=eq.<uuid>&class_id=eq.<uuid>&start_date=lte.<YYYY-MM-DD>&or=(end_date.is.null,end_date.gt.<YYYY-MM-DD>) and select id,student_id,class_id,start_date,end_date,status. Fetch student details via existing student RLS and explicit tenant filters; do not infer payment eligibility from enrolment. Payment and attendance roles need later restricted read paths; no broadening of access here. Active/future nonempty coverage blocks existing student/class archive operations; end current and future enrolments first, including previously scheduled withdrawals until their cutoff. Existing guardian/recipient, teacher assignment and session archive guards remain. Historical/zero-day rows retained when archive succeeds.

## Testing and deployment

Candidate supabase/drafts/enr-02-enrolment-management.sql. Isolated rollback SQL verifies multi-class teacher/student and distinct rosters, overlap including terminal date coverage, adjacent/re-enrolment, archive guards, historical completion via disposable seeded elapsed fixture, no direct writes, session/permission revocation, audit replay. No hosted DB writes until approved merge and green post-merge checks. Reconcile actual migration version after deployment. Hosted 67-request collection supabase/tests/postman/enr-02-enrolment-management.postman_collection.json uses existing synthetic development environment, allowFixtureCreation=YES, enrolmentDeploymentConfirmed=YES only after confirmed deployment, one full ordered run, keep variable values off. It creates three classes, three students, one teacher and six enrolments across two institutes. It deliberately retains one A student and class with one nonempty WITHDRAWN future coverage until the cutoff (local today +7); cannot shorten terminal history or archive them early. All other created enrolments cancelled and other fixtures archived on success. Review and archive remaining synthetic student/class after cutoff via authorized operations, no direct writes or history deletion. Positive hosted completion and delegated staff tests not covered by this collection; SQL simulation covers them. No production or actual student data. 
