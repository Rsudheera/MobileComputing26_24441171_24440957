# CLS-02 — Core class operation API
POST /rest/v1/rpc/class_operation with publishable apikey and authenticated Bearer JWT. Body: {"target_institute_id":"<uuid>","operation":"CREATE_CLASS","payload":{...}}. Returns {"id":"<uuid>","operation":"..."}; GraphQL reads remain unchanged. All writes require live confirmed non-anonymous owner/session, use tenant lock then membership/class/session locks and audit in same transaction. No direct client table grants changed.
Operations:
- CREATE_CLASS / UPDATE_CLASS: name, class_code, subject, optional grade_level, batch, capacity; UPDATE_CLASS requires class_id and full replacement fields. Code uppercased, unique per institute.
- ARCHIVE_CLASS: class_id. Refuse if scheduled sessions remain; preserve history. No hard delete. Future enrolment obligations must check archive state.
- SET_MONTHLY_FEE: class_id, amount (positive LKR <=2 decimals), due_day (1–31), effective_from (today or future local date); append chronological version, close old open period. PAY-02 defines short-month due-date clamp and obligation creation; custom cycle deferred pending semantics.
- SET_SCHEDULE: class_id, weekday ISO 1–7, start_local_time, end_local_time, venue_name, effective_from, optional replace_rule_id. Version instead of rewriting historical sessions. Reject overlapping class or same normalized venue for active rules within institute. No teacher conflict/override yet; archived classes excluded. Existing dated sessions not auto-rewritten.
- CREATE_SESSION: class_id, starts_at/ends_at ISO offset or Z, venue_name; future same-local-day sessions, derive session_date from institute timezone. Reject overlaps for class or venue among scheduled/completed sessions.
- CANCEL_SESSION: class_id, session_id, reason. Future scheduled unfinalized only.
- RESCHEDULE_SESSION: class_id, session_id, reason, starts_at, ends_at, venue_name. Preserve original status/history and create linked replacement. Notifications later. Attendance module must coordinate same locks and check statuses before writing.
Date/time input validation: effective dates use YYYY-MM-DD; local timetable times use HH:MM or HH:MM:SS (optional fractional seconds), hours 00–23, with no timezone or midnight rollover; dated sessions use YYYY-MM-DDTHH:MM:SS[.fraction]Z or an explicit ±HH:MM offset. Reject relative/infinite dates.
The core RPC returns the existing id/operation object, not the final DOC-05 envelope. PostgreSQL errors include 42501 (authorization), 22023 (validation), 23505 (duplicate) and 23P01 (overlap); malformed casts can produce other SQLSTATEs. Do not assume all errors map to one HTTP status. Stable application error/envelope mapping remains a contract follow-up.
The reviewed RPC is deployed to development as migration 20261209112826_cls_02_class_operations. The historical draft is retained for reference; the migration is authoritative and must not be applied twice. The isolated CI uses the tracked migration. The developer reported all 33 core HTTP regression requests passed; this does not establish recurring generation acceptance.
Teacher assignment, custom fee cycle, and conflict override remain outstanding. No retry idempotency ledger for class operations; unique constraints reject duplicates and UI must refetch before retry. Use synthetic test data only. SQL rollback test with live disposable session and restricted roles; deploy after PR review, run basic assertions, reconcile exact migration. Inspect venue names/IDs and schedule semantics before actual rollout. Review priority is core class/people/enrolment/payment/card/attendance first; secondary functions and advanced tests later, release gates remain mandatory.

## CLS-02.8 — Recurring session generation (deployed to development)

SRS CLS-02 requires dated timetable occurrences and retained session history; DOC-05 specifies authorized generation without duplicate occurrences. The reviewed implementation extends the same authenticated class_operation RPC. Deployed to development as migration 20261209122535_cls_02_recurring_session_generation after PR #9 merged. The historical draft is retained for reference; do not reapply it.

Request body:
```json
{
  "target_institute_id": "<institute-uuid>",
  "operation": "GENERATE_SESSIONS",
  "payload": {
    "class_id": "<class-uuid>",
    "from_date": "2027-01-01",
    "to_date": "2027-02-01"
  }
}
```

Example result (illustrative IDs):
```json
{
  "id": "<class-uuid>",
  "operation": "GENERATE_SESSIONS",
  "created_count": 4,
  "skipped_existing_count": 0,
  "skipped_past_count": 0,
  "session_ids": ["<session-1>", "<session-2>", "<session-3>", "<session-4>"]
}
```

- Owner-only; current confirmed non-anonymous user and live session, active institute/membership, tenant-scoped active class. The existing institute/member/class locks and public security-invoker wrapper remain unchanged.
- Use ISO dates in institute timezone, from_date inclusive and to_date exclusive; from_date must be today or later. Implementation limits (not SRS targets): 1–90 calendar days, at most 200 timetable occurrences per request, including skipped occurrences.
- Match ISO weekday, active rule and half-open effective period [effective_from,effective_to). Convert each local start/end using the institute timezone, rejecting invalid local times and overnight occurrences. PostgreSQL resolves ambiguous fall-back times; DST-specific policy/testing is not established. Today’s elapsed occurrences with no existing session are skipped.
- Occurrence identity is class + absolute start timestamp. Existing rows of any status at that start are preserved without changing time, venue or status; cancelled/rescheduled originals are not recreated. A changed start is a distinct candidate, not a rewrite of an old dated session. Review existing dates before regenerating after changing start times; overlapping live sessions cause a conflict. Multiple nonoverlapping times per day remain supported.
- Reject overlapping scheduled/completed sessions for the class or normalized venue with SQLSTATE 23P01. One conflict or validation failure aborts the whole request, including audit writes. Serialize through the existing institute lock shared by supported write operations; privileged direct SQL outside this convention is not covered. Parallel stress testing remains outstanding.
- Return class ID (not a session ID), count of created sessions, counts of skipped existing/elapsed occurrences, and newly created session IDs in chronological order. A repeat request can return zero new IDs. An empty timetable or no matching weekdays is a valid no-op. Audit each new session, not skipped occurrences.
- No fee, attendance, notification, teacher assignment, or reasoned conflict override side effects. This is an explicit owner-triggered operation, not a scheduled background job.
- Both SQL suites passed pre-merge and post-merge CI for PR #9. The tracked migration is the authoritative recurrence SQL. Retain the prior applied migration unchanged. After deployment run supabase/tests/postman/cls-02-recurring-session-generation.postman_collection.json once against the private synthetic development environment with allowFixtureCreation=YES; archive test class and retain session history. Do not run against production or before deployment. Real JWT/HTTP results are pending.
