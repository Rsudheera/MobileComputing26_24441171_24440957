# ATT-04.5 — Retained synthetic register HTTP acceptance

Collection: [att-04-session-finalization.postman_collection.json](../supabase/tests/postman/att-04-session-finalization.postman_collection.json). 50 ordered requests. ATT-04.4 CI passed; all 40 migrations match development. Collection JSON and JavaScript syntax checked, hosted execution pending.

## Before running

Use the existing development environment (baseUrl https://gbyvposqacszorbagsuy.supabase.co, publishableKey, ownerAEmail, ownerAPassword, ownerBEmail, ownerBPassword, staffEmail, staffPassword, ownerAInstituteId, ownerBInstituteId). Set finalizationDeploymentConfirmed=YES, finalizationHeldFixturesConfirmed=YES, finalizationImmutableFixturesAccepted=YES, finalizationCorrectionFixturesAccepted=YES only after reviewing and accepting the permanent synthetic closure, absence and correction events. No fixture creation or cash consent needed: no students, fee obligations, payments or cards created. No service key. Exact retained synthetic owner A institute and membership, distinct synthetic institutes/accounts, active membership and timezone verified.

Run after December 14, 2026 23:45 Asia/Colombo (18:15 UTC), preferably December 15 or later. Collection checks client time on every request and server checked_at against ends_at during both register preflights. It requires exact known ATT2/ATT3 fixture identities, unfinalized SCHEDULED sessions, original Present records, zero corrections and expected roster/payment states. It will stop on mismatches. Confirm synthetic sessions are treated as held for testing; never finalize a real session merely because scheduled end passed. One iteration only. No parallel writes or blind rerun after any failure: immutable closure/corrections may already have committed. Request local credentials/tokens must not be shared. Do not save sensitive runner exports.

## Tests

Verify existing QR one-person register and manual three-person register, cancelled-session exclusion, foreign/anonymous access denial, staff preview according to existing permission, exact preview fingerprints and explicit held confirmation, stale confirmation rejection, correction before finalization denial. Finalize ATT2 with one Present and no absences, ATT3 with one Present and two date-eligible absences (unpaid/ungenerated status remains separate). Repeat closure, assert original evidence unchanged and closed register fixed. Reject unpaid/ungenerated Present correction, blank reason, foreign admin, no-change. Correct originally paid manual Present to Absent, retry same key, reject conflicting key and stale version, check effective summary, restore Present with original paid coverage, replay old event without reverting current status, verify two history pages and original closure summary. Compare payment history before/after. No new payments or cards, no absence SMS or other notifications. Sequential hosted acceptance; independent-session races are covered in CI.

## Expected hosted reconciliation

| Metric | Before | After |
|---|---:|---:|
| Payments | 7 | 7 |
| Allocations | 8 | 8 |
| Fee obligations | 12 | 12 |
| Cash/allocated LKR | 14400 | 14400 |
| Card versions | 8 | 8 |
| Stored active cards | 0 | 0 |
| Original attendance rows | 2 | 4 |
| Original Present | 2 | 2 |
| Original Absent | 0 | 2 |
| Protected finalizations | 0 | 2 |
| Correction events | 0 | 2 |
| Audit events | 411 | 417 |

After successful run verify exactly two closure audits, two absence audits, two correction audits, unchanged original QR/manual rows, two original Present and two Absent, current effective status restored to the same counts, no financial discrepancies. Existing cancelled future sessions remain excluded. Retain all evidence. No new migration or production change.

## Frontend handoff

Use session register with live ATTENDANCE_RECORD, separate payment status and attendance. Preview only ended held sessions, show exact reviewed roster and confirm explicitly; send token and held_session_confirmed true. Refresh on PREVIEW_CHANGED or ROSTER_REVIEW_REQUIRED; never automatically finalize. Treat ALREADY_FINALIZED as committed original closure, not new success event. Frozen roster count does not expand with later enrolments. Corrections use expected_version, persisted intent UUID, mandatory reason; use exact retry on transport failure, refresh on VERSION_CHANGED, do not display historical replay as latest effective state. Current register reflects latest correction, finalization summary remains original. Preserve recording method and timestamp. No grace, offline recording, notification trigger or production release in this slice. Finalized-only correction and paid coverage by closure time are implementation decisions requiring policy approval before production. Attendance SMS and reporting are separate. No external tracker or SRS edits.
