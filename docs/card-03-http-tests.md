# CARD-03.3 — Hosted QR validation acceptance and frontend handoff

Collection: [card-03-qr-validation.postman_collection.json](../supabase/tests/postman/card-03-qr-validation.postman_collection.json). 65 ordered requests including 23 validation RPCs. One iteration, dedicated development synthetic institutes only. CARD-03.1 is deployed as 20261214101032_card_03_session_validation; CARD-03.2 independent-session SQL CI passed. Collection JSON and embedded JS syntax checked; developer reported all Postman tests passed on 2026-12-14.

## Environment and fixture consent

Reuse PAY-03/04 and CARD-02 environment: baseUrl https://gbyvposqacszorbagsuy.supabase.co, publishableKey, ownerAEmail, ownerAPassword, ownerBEmail, ownerBPassword, staffEmail, staffPassword, ownerAInstituteId, ownerBInstituteId. Set allowFixtureCreation=YES and new scanDeploymentConfirmed=YES, scanImmutableFixturesAccepted=YES, scanCashFixturesAccepted=YES only if you agree to permanent synthetic financial/card records. The old payment/card opt-ins are not required. Dedicated synthetic institute name markers, distinct accounts, owner/staff memberships and Asia/Colombo timezone are verified before any business write. No service key. Run when at least three future local dates remain this month and finish before local midnight. Do not run another fixture suite simultaneously; do not blindly repeat on failure.

Previous CARD2 fixtures are all retired and archived; no raw tokens are recoverable from their digests. For a genuine positive validation test this collection creates one new CARD3 synthetic student, three classes (one paid class and comparison classes in institutes A and B), two original sessions, two comparison sessions, one enrolment, one immutable full-coverage LKR 2000 fee obligation, one synthetic payment and allocation. It reschedules the second original session onto an uncovered local date (creates a successor), issues one card, replaces it once and revokes the successor. The enrolment is withdrawn, student archived, live sessions cancelled, and all three classes archived. No real cash or student information. No new attendance record, notification, fee adjustment, refund or real card delivery. Retain financial and card history.

## Test coverage

- Initial and repeated VALID for both covered sessions; exact safe display and context metadata, binding:false, session_is_today:false. These future synthetic sessions are preview only, not open for check-in.
- Actual staff ATTENDANCE_RECORD permission inspected without changing grants. Invalid/missing JWT and anonymous callers denied.
- Malformed/null/unknown tokens, unknown or mismatched session, wrong class, foreign administrator denial and wrong institute when an authorized owner of B possesses the exact synthetic token. Negative business responses must contain exactly status, valid:false, binding:false.
- A covered session rescheduled to a date not in the immutable snapshot: old session SESSION_NOT_OPEN, replacement OUTSIDE_COVERAGE. This tests current conservative policy, not a final entitlement decision.
- Old token REPLACED, replacement VALID; exact replacement replay does not generate another card. Withdraw enrolment -> ENROLMENT_INACTIVE, archive student -> STUDENT_INACTIVE, revoke replacement -> REVOKED, cancel session -> SESSION_NOT_OPEN.
- Final two retired versions, preserved original receipt and one additional LKR 2000 daily payment, no duplicate payment on any scan.

Elapsed-period expiry, finalised session, additional staff and independent connection races already passed rollback/concurrency CI, not separately simulated with hosted clock changes. Positive token responses are held only in run-local pm.variables for subsequent synthetic scans; clear them on normal completion and handled assertion/preflight failure. Runner responses, request history and Console may contain synthetic QR tokens and JWTs; never export them or share full request/response bodies, screenshots containing tokens, credentials or raw logs. Disable response persistence where available and discard run-local data after testing. Invalid JWT is generated at runtime instead of a literal bearer value. No actual token is embedded in the repository.

## Expected independent reconciliation

| Metric | Verified before | Expected after one successful run |
|---|---:|---:|
| Payment headers | 4 | 5 |
| Allocations | 5 | 6 |
| Fee obligations | 8 | 9 |
| Recorded and allocated LKR | 8400 | 10400 |
| Card versions | 3 | 5 |
| Stored ACTIVE versions | 0 | 0 |

Expected new card audits: one issue, one replacement, one revoke; new payment audit one, no additional validation-created business events. Baseline 352 audit events; other fixture operations add audits. Verify the new chain is REPLACED then REVOKED and the original CARD2 chain remains unchanged; verify archive, session status, financial allocation and payment audit reconciliation independently after the developer reports acceptance. If failure after any write, report request name and redacted error; do not rerun to create fresh immutable payments.

## Frontend handoff (Ruwan)

See [session validation API](card-session-validation.md), [concurrency contract](card-validation-concurrency.md), [card lifecycle](card-lifecycle.md). Call validate_class_card using authenticated user JWT and publishable key, current institute/class/session IDs and exact opaque scanned token (64 lowercase hex). Do not trim/normalize arbitrary invalid input into a valid token. Check ATTENDANCE_RECORD. Pause/debounce scanner while request in flight; discard response if institute/class/session/account changed. Map business statuses to clear localized messages; 42501 requires authorization/session recovery, transport failure is unknown, not valid or invalid. VALID is eligibility only; display student name/code and selected session, never show Present or send a guardian message based on it. Do not trust a cached or client-supplied validation result. Do not retain raw token in logs, analytics, clipboard, public URLs or general cache. QR token possession is not proof of physical presence.

ATT-02 must revalidate atomically under the same lock and add unique student/session attendance, retained card reference and actual check-in/register policy. ATT-04 finalization, notification events, device/camera and offline queue policy, rate limiting and gateway token/log retention remain release gates. Cross-date reschedule entitlement and exact check-in timing remain unresolved; no optimistic or offline attendance recording. No real student rollout until release gates pass. This PR is documentation and Postman collection only; no new migration or hosted writes by assistant, no production changes. External tracker and SRS unchanged.

## Verified CARD-03 backend acceptance — 2026-12-14

PR #71 merged at f945b881448d39d565554271f0078935cffa9927. Pre-merge SQL/repository CI 49266296349 / 49266296203 and post-merge 49267122182 / 49267122204 passed. Developer reported all Postman tests passed; exact executed assertion count and Runner export were not supplied. Independent read-only inspection verified all 33 migration filenames matched development history, five payment headers, six allocations, nine obligations, LKR 10400 recorded and allocated, 377 audit events, zero allocation and payment audit discrepancies. CARD2 retains three retired versions and CARD3 retains version 1 REPLACED (LOST) and version 2 REVOKED (COMPROMISED), with archived synthetic students/classes. Zero stored active cards. Total audits: two ISSUE_CLASS_CARD, three REPLACE_CLASS_CARD, two REVOKE_CLASS_CARD and five RECORD_CASH_PAYMENT. Planned QR eligibility backend acceptance complete, not actual attendance or device acceptance. No further hosted writes. See [attendance foundation](attendance-foundation.md).
