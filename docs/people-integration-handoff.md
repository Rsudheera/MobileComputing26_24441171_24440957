# PER-03.7 — People integration and Flutter handoff (deployed to development)

## Verified baseline and scope

PR #30 merged at 6cc93fd; identical tested tree, post-merge SQL 48950353736 and repository 48950353589 passed. Development migration history contains 14 migrations through 20261212072635_per_03_guardian_recipients. The developer reported all 75 PER-03.6 hosted requests passed. Read-only hosted verification: 7 students and 3 guardians, none active; zero active links or recipients; no enrolments table. Existing teacher UI, teacher assignment repository and class integration are present in develop. The current InstituteShell routes owner teacher screens and class screens; student and recipient modules remain placeholders. No Flutter changes in this PR.

SRS v1.1 PER-01/02/03 (teacher records; student registration with guardian contact and configured recipients; normalized contacts and duplicate warnings), AUTH-02/03 (tenant/permissions), NFR-06 (privacy), ATT-05 and MSG-02 (recipient evidence only). AC-02 still depends on the future enrolment implementation. No student/guardian/teacher accounts, payment, enrolment, messaging or production rollout in this slice.

## New APIs

Both are security-invoker RPCs, authenticated only, empty search_path. No new direct table grants or elevated read permissions. Existing RPC signatures and policies are unchanged.

### POST /rest/v1/rpc/register_student

One atomic transaction, composed from the existing student, guardian and recipient operations. ENROLMENT_MANAGE required; RECIPIENT_MANAGE additionally required when any recipient is selected. Existing operations enforce live confirmed session and recheck current permissions under institute locks. Invalid final recipient rolls back student, newly created guardians, links, earlier recipients and audits. No hard deletes or implicit messages.

```json
{
  "target_institute_id": "<institute UUID>",
  "payload": {
    "student": {
      "student_code": "S-001",
      "full_name": "Synthetic learner",
      "phone": "0712345678",
      "email": "learner@example.invalid"
    },
    "guardians": [
      {
        "guardian": {"full_name": "Synthetic parent", "phone": "0771234567"},
        "relationship_label": "Parent",
        "is_primary": true
      }
    ],
    "recipients": [
      {
        "purpose": "ATTENDANCE",
        "recipient_type": "GUARDIAN",
        "guardian_index": 0,
        "channel": "SMS",
        "permission_status": "RECORDED",
        "contact_verified": true
      },
      {
        "purpose": "PAYMENT",
        "recipient_type": "STUDENT",
        "channel": "SMS",
        "permission_status": "NOT_REQUIRED",
        "contact_verified": true
      }
    ]
  }
}
```

Guardians: one to five per request, at least one must have a normalized phone (registration requirement); choose exactly one existing guardian_id or new guardian object per entry. An existing active guardian can be reused for siblings. Relationship label optional, is_primary optional/default false; one active primary maximum. guardian_index is zero-based in this request, required only for GUARDIAN selections; STUDENT selections omit it. No foreign IDs, duplicate guardian IDs or arbitrary destinations. Maximum four recipient selections, one per purpose. All lists must be explicitly provided. Empty recipients are allowed (e.g. enrolment-only staff or pending verification); response lists missing purposes, which UI must show as not configured, not as consent. No automatic default or attendance opt-in. Required fields and contact constraints remain those of underlying APIs. The limit and missing-purpose behavior are implementation decisions, not SRS numeric commitments. Manual admin attestation is not automated verification. 32 KB input cap.

Response: id (student UUID), operation REGISTER_STUDENT, guardian_ids in input order, recipient_ids in input order, duplicate_warning (possible_duplicate, matching_count, name_match, phone_match, email_match), configured_purposes and missing_purposes arrays. Success is committed before response; duplicates are advisory except unique code. 22023 validation, 23505 duplicate code/primary, 42501 authorization. Do not blindly retry an ambiguous request; refresh by student code and reconcile before retrying. No separate idempotency key. Full registration applies to new students; existing students use separate update/link/revoke APIs.

### POST /rest/v1/rpc/student_directory

```json
{
  "target_institute_id": "<institute UUID>",
  "search_text": "S-00",
  "status_filter": "ACTIVE",
  "after_code": null,
  "page_size": 50
}
```

ENROLMENT_MANAGE required. Search literal case-insensitive substring of code/name or normalized phone; empty searches all; status ACTIVE (default), ARCHIVED, ALL. Page size 1–100, default 50, sorted by unique student_code. Pass next_after_code into the next page unchanged; reset cursor when filters change. Mutable codes/records mean paging is not a snapshot across requests. Response items include id, student_code, full_name, phone_e164, email, active, duplicate_warning (same-tenant exact normalized contact / folded name or email including archived matches, excludes self), active_guardian_count, primary_guardian (id/name or null), configured_purposes (array only if caller has RECIPIENT_MANAGE; null otherwise). Response also has has_more, next_after_code (null at end), recipient_summary_authorized. RLS enforces every join; no recipient destination or evidence is returned by this summary. Existing student read access model (active membership, no extra live-session lookup on reads) retained. Recipient-only staff cannot use this directory unless also granted ENROLMENT_MANAGE. No total count, fuzzy search or performance SLA.

## Existing APIs and UI handoff

See docs/teacher-management.md, docs/student-management.md, docs/guardian-recipient-management.md for exact field contracts.

| API | Permission / integration |
|---|---|
| teacher_operation, teacher_assignment_operation | Owner-only; existing teacher repository and assignment repository |
| class_operation | Owner-only writes; existing class/session/timetable integration |
| student_operation | ENROLMENT_MANAGE create/update; owner archive; full replacement of contacts |
| guardian_operation | ENROLMENT_MANAGE create/update/link/unlink; owner archive |
| recipient_operation | RECIPIENT_MANAGE select/upsert/revoke; explicit admin-attested contact and permission |
| register_student | ENROLMENT_MANAGE plus RECIPIENT_MANAGE for nonempty recipients |
| student_directory | ENROLMENT_MANAGE; recipient summary gated separately |

### Suggested next Flutter tasks (Ruwan)
1. Student repository/model: typed registration payload/result and directory page parsing, cursor reset on filters, session/tenant switching protection; use publishable key plus user JWT; no service role or PII logs.
2. Student directory and detail: code/name search, active/archive filter, primary guardian/count, advisory duplicate badges, configured-purpose status only when authorized. For details load student, guardian links and guardians under tenant filters; load recipient records only with RECIPIENT_MANAGE. Do not interpret null summary as no recipients.
3. Registration form: optional student contacts, at least one guardian with phone, reuse existing guardian or create, primary selection, separate recipient choices, contact/permission attestation; show missing purposes as pending. No silent defaults; do not send notifications. Submit once with register_student; show duplicate warning after success and refresh.
4. Edit workflows: use full replacement student/guardian APIs; revoke active recipients before changing relevant contact, unlink or archive. Explicit confirmations, archive owner-only, guardian links soft-deactivated. Render 22023 validation/business guard, 23505 duplicate/primary, 42501 authorization, 23P01 teacher calendar conflict with details. Refresh after uncertain write; clear state on logout and institute switch.
5. Run flutter pub get, flutter analyze and flutter test. Add repository parsing and widget tests for role gating, registration validation, missing recipient permission, duplicate warning, pagination, archived state and network failures. Run synthetic hosted acceptance on development only; no real minors' data or messaging. Check existing owner-only teacher screens and assignment conflicts; no new Flutter files modified by backend PR.

Registration and directory remain online-only. Pending: positive delegated staff hosted testing, actual device acceptance, production consent/retention and automated contact verification, configurable reasoned teacher conflict overrides, provider setup and dispatch safeguards, enrolment archive guards, numeric concurrency/performance assessment deferred per SRS. Message delivery is not implemented.

## Tests and deployment

PR #31 merged at 1026eb2, identical tested tree, pre/post-merge CI passed (post SQL 48951664260 and repository 48951664161). Applied exact reviewed blob 7ad783306fd724d6a87cbd179ee3dc9fb8b7b702 to development Supabase as 20261212082230_per_03_people_integration. Verified both RPC signatures, security invoker, empty search_path, authenticated execute only, registration volatile and directory stable. All four people tables retain RLS, no direct authenticated writes or anonymous SELECT. Existing row counts unchanged (7 students/3 guardians/3 links/5 recipients/16 assignments/15 teachers/21 classes/19 sessions/9 rules/168 audits). Existing security advisor findings unchanged. Tracked migration authoritative; do not reapply historical draft. Isolated SQL regression proves transaction rollback, duplicate/contact semantics, shared guardian reuse, tenant isolation, bounded directory paging/filters, role-gated summary, missing live session on write, revocation and grants. All prior regression suites retained. Hosted collection 42 requests uses existing synthetic development environment, allowFixtureCreation=YES and peopleIntegrationDeploymentConfirmed=YES ONLY after deployment verification. One full ordered run, keep variable values off. Creates 3 synthetic students, 2 guardians and 4 recipient versions and revokes/unlinks/archives them on success. Actual hosted acceptance pending. Hosted acceptance remains pending; deployment reconciliation is a separate PR. No frontend or production changes.
