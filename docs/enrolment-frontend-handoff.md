# ENR-02.3 — Enrolment frontend and downstream handoff

## Status and evidence — 2026-12-12

Backend core is deployed to development, not production. ENR-02.1 migration 20261212084639_enr_02_enrolment_management; ENR-02.2 migration 20261212092246_enr_02_roster_integration. Developer reports all 67 and 58 respective hosted Postman requests passed. SQL and repository CI independently verified: PR #34 runs 48954210782/48954210789 and PR #36 runs 48957434827/48957434853. PR #34 merged; PR #36 ready for review, not merged at writing. This documentation branch depends on PR #36; merge it first. Read-only hosted check: 11 enrolments, all withdrawn, 10 zero-day cancellations, one nonempty period ending 2026-12-19. Preserve these records; do not delete or bypass the cutoff/archives. Actual device acceptance, positive delegated staff hosted tests, nonempty archived historical roster hosted testing and concurrency stress remain outstanding.

SRS v1.1 ENR-01: separate student/class records with start/optional end and Active/Withdrawn/Completed status; prevent overlapping duplicates. ENR-02: retain history; withdrawal stops future charges under agreed policy and preserves previous payment/attendance. The latter financial/attendance integration is not implemented yet. AC-02: same teacher assigned to two classes, same student enrolled in both, distinct rosters, no teacher/student sign-in. Backend multi-class scenario has SQL and hosted coverage; actual frontend scenario remains open. AUTH-02/03, NFR-02/03/06 apply. No new login accounts.

## Existing Flutter integration points (verified at PR #36 head c9016ac)

- apps/mobile/lib/core/navigation/institute_destinations.dart: Students already appears only with ENROLMENT_MANAGE. Keep class catalogue visibility separate from roster permission.
- apps/mobile/lib/core/navigation/institute_shell.dart: ClassScreen is wired; Students destination currently falls through to unimplemented-module placeholder. Home workspace tile also describes placeholder modules. Add a real student destination and update tile subtitle when available.
- apps/mobile/lib/features/institute/data/models/institute_context.dart: hasPermission is an owner/grant-based UI capability, not a server authorization substitute. Do not use isOwner alone to gate enrolment.
- apps/mobile/lib/features/classes/data/class_repository.dart: ClassSource interface and ClassRepository use injected SupabaseClient, tenant-filtered reads, session identity check and server-acknowledged RPC writes. Follow this pattern for enrolment, but additionally discard stale results when institute/filter changes, even if authenticated user is unchanged.
- Proposed new feature paths (not existing code): features/enrolments/data, features/enrolments/presentation; coordinate student features with PER-02/ENR-01. No Flutter files changed by this handoff.

## API reference and typed repository contract

See [lifecycle](enrolment-management.md), [roster/history](enrolment-roster-integration.md), [student registration/directory](people-integration-handoff.md), [guardian/recipient rules](guardian-recipient-management.md). Use the deployed user JWT and publishable key; never embed a service key. Use ENROLMENT_MANAGE for all enrolment API calls; recipient permission only for recipient fields/configuration. Existing owner-only class editing stays owner-only.

| Repository operation | RPC | Input | Result |
|---|---|---|---|
| createEnrolment | enrolment_operation | target_institute_id, operation CREATE_ENROLMENT, payload student_id/class_id/start_date/end_date | id, operation, status, end_date |
| withdrawEnrolment | enrolment_operation | operation WITHDRAW_ENROLMENT, payload enrolment_id/end_date | same |
| completeEnrolment | enrolment_operation | operation COMPLETE_ENROLMENT, payload enrolment_id/end_date | same |
| loadRoster | class_roster | target_institute_id, target_class_id, as_of, search_text, after_code, page_size | class, as_of, items, has_more, next_after_code |
| loadStudentHistory | student_enrolment_history | target_institute_id, target_student_id, as_of, coverage_filter, after_start_date, after_id, page_size | student, as_of, items, has_more, next_cursor |
| loadStudentDirectory | student_directory | existing arguments | existing response plus enrolment_as_of and item current_class_count/upcoming_class_count |

Model UUIDs as strings; use strict date-only YYYY-MM-DD serialization, not UTC datetime conversion. Parse nullable end_date and pagination fields explicitly. Keep stored status (ACTIVE/WITHDRAWN/COMPLETED) separate from derived coverage (CURRENT/UPCOMING/HISTORICAL/CANCELLED); do not reject a valid covered withdrawn row. Validate result shapes and expected operation/ID; expose unexpected responses as unconfirmed, not success.

## Suggested ENR-01 frontend sequence (Ruwan)

1. Add typed repository/model and injectable test source. Wire to existing institute shell using capability ENROLMENT_MANAGE. Scope each request to selected institute. Clear selected IDs, rows, cursors and pending results on logout/tenant switch/permission revocation. Keep students screen dependency explicit; coordinate with PER-02 student directory and registration rather than duplicate screens.
2. Student list: show current_class_count and upcoming_class_count, directory as-of date, search and active/archive filter. Keep duplicate and guardian/recipient behavior from PER-03.7; null configured_purposes means unauthorized, not zero recipients. Student detail has class history and Enrol in class action for active students.
3. Class detail: add Students/Roster section with as-of date, literal code/name search, page size default 50 (1–100), loading/empty/error states and Load more. Display archived historical records when covered. Use returned date and next_after_code unchanged; reset on search/date/class/institute change. Do not treat current student name/class title as historical snapshot. No total-count field or attendance/payment state implied.
4. Enrolment creation: choose active student and nonarchived class, start today or future in institute timezone, optional end strictly after start. Submit exactly one RPC per selected class; multiple selections are separate records, not an atomic batch. If partial multi-class success, report each result and refresh. Disable repeat taps; on timeout refresh the student's history to reconcile before retry. Duplicate overlap: 23P01 detail ENROLMENT_PERIOD_CONFLICT. Never silently re-open an old enrolment.
5. Withdrawal/completion: show explicit exclusive end date and confirmation explaining coverage stops on that date. Future withdrawal is stored WITHDRAWN immediately but still covered until cutoff. Equal start/end is a zero-day cancellation only when not retroactive. Completion requires elapsed nonempty period; past date allowed only to close the unchanged planned end. No shortening/reopening terminal history, no extension, no backdated creation. Keep history and offer re-enrolment from permitted new dates. No claims about future fee adjustments until PAY-02 policy is implemented.
6. Error handling: 42501 denied permission/session (refresh access, no success); 22023 invalid date/state/foreign ID/blocked archive; 23P01 overlap; PGRST202/42883 unavailable API. Existing class archive error mapper handles scheduled sessions but not enrolment guard; add specific safe message for "End current and future enrolments before archive" in student and class UI. All mutations online-only, refresh roster/history/directory after confirmed success. No optimistic success, no PII in logs. Accessible English UI and responsive layout.

## Date examples and integration acceptance

Example: a record starts 2027-01-01, ends 2027-01-15 and is WITHDRAWN. On Jan 10 roster includes it and history says CURRENT. On Jan 15 it is absent and history says HISTORICAL. A new period starting Jan 15 is adjacent and valid. A zero-day cancellation is never roster coverage or upcoming class count. Distinct classes are counted, not periods; the same class can count in current and upcoming if separate periods exist.

| Test | Required outcome | Evidence status |
|---|---|---|
| Same teacher and student in two classes | Distinct rosters and no new login accounts | Backend multi-class tested; device/no-login end-to-end pending |
| Adjacent vs overlapping dates | Adjacent succeeds, overlap returns 23P01 | SQL and user-reported hosted pass |
| Withdrawal cutoff and cancelled periods | Correct date-derived labels, no duplicate coverage | SQL and user-reported hosted pass; UI pending |
| Current/upcoming counts | Distinct class counts, zero-day excluded | SQL and user-reported hosted pass; UI pending |
| Archived historical coverage | Nonempty prior coverage remains visible | SQL pass; hosted/device pending |
| Owner vs delegated staff vs restricted staff | ENROLMENT_MANAGE permits, restricted staff denied | SQL positive delegated; hosted restricted user-reported pass; hosted positive/device pending |
| Wrong institute/IDs | No foreign roster/history/write | SQL and user-reported hosted pass; UI pending |
| Pagination, same-date tie | No duplicates, fixed filters/date, both history cursor fields | SQL and user-reported hosted pass; UI pending |
| Tenant/session switch during async request | Stale response discarded; no PII carried over | Flutter tests pending |
| Network failure/repeated taps | No false success; reconcile before retry | Flutter tests pending |
| Student/class archive with future coverage | Block and explain; retain history | SQL and user-reported hosted pass; UI pending |

Run flutter pub get, flutter analyze, flutter test; add repository parsing/error and widget tests with injectable sources. Perform synthetic development device acceptance with explicit fixture opt-in. Do not test on production or real minors. Positive delegated staff fixture requires separate authorized setup, not granting the restricted existing test account broad permission. Do not archive the retained ENR-02.1 fixture until its cutoff. 

## Next backend dependency — PAY-02 (tracker)

Tracker PAY-02 is fee obligation generation, corresponding principally to SRS PAY-01. Read SRS section 8 and fee-setting contracts before design. SRS requires full-settlement obligations, configured per-class fee cycle, amount and due date, historical settings preserved, no discount/waiver/grace or cancellation adjustment in Phase 1. The enrolment data provides date coverage, not a financial policy. Define period identity, how mid-period enrolment and withdrawal affect an obligation, applicable effective fee version and due-date semantics (including CUSTOM and month boundaries), treatment of existing outstanding versus paid obligations and generation idempotency before implementation. Do not silently prorate or delete history. Payment, receipt, card, attendance and provider dispatch remain separate later slices. No fees generated by this handoff.

## Boundaries

ENR-02.3 is documentation only. No migration, deployed behavior or frontend change. Actual Flutter ENR-01 stays with Ruwan. Core backend acceptance can be recorded once migration reconciliation and this handoff merge; ENR-02's future financial integration and unresolved policy/tests remain tracked separately. Numeric volume/recovery targets deferred per SRS, no claim of production readiness.
