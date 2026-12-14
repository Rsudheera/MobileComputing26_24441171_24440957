# CARD-03.2 — Scan security and independent-session concurrency

## Status

Regression suite merged and passed pre-merge and post-merge CI. The CARD-03.1 reviewed migration is already deployed to development as 20261214101032_card_03_session_validation. This PR reconciles that exact filename, adds concurrency coverage and documents the scan/write boundary. No new database migration or hosted business write.

## Concurrency contract

The public validate_class_card RPC authorizes ATTENDANCE_RECORD, verifies a live session and user before and after acquiring the institute/membership locks, then resolves the opaque token and current selected-session eligibility. All supported card lifecycle and class cancellation operations lock the same institute. Under READ COMMITTED, a waiting scan must observe the preceding committed operation, or the unchanged state after rollback. Independent institutes must not wait on each other's institute lock. A VALID result is a point-in-time, nonbinding eligibility check; the UI must never treat it as attendance, cache it as permission to record later, or use it after an institute/class/session switch. ATT-02 must acquire the same lock, rerun live authorization and the private evaluator in the attendance transaction, enforce the actual check-in window/register status, and rely on a unique student/session constraint. A scan before a concurrent revocation is not a reservation.

## Independent-session CI coverage

The standard-library Python runner uses independent authenticated psql connections and an administrative monitor inside a disposable clone (card03_ci) of the migrated CI database. It verifies actual lock dependencies via pg_blocking_pids and an idle-in-transaction marker rather than timing-only assumptions. It uses generated synthetic tokens only, does not print token-bearing responses, and drops the clone in finally.

- Same-institute owner and attendance-only staff scans serialize; both return nonbinding VALID when state is unchanged. A different institute can validate independently while the first holds its lock.
- Rolled-back replacement leaves original token VALID and successor absent. Committed replacement makes a waiting old-token scan return REPLACED, and a new-token scan returns VALID.
- Deleting or expiring the waiting scanner's auth session causes 42501 after the lock is released.
- Rolled-back cancellation leaves selected session eligible. Committed revocation returns REVOKED; committed cancellation returns SESSION_NOT_OPEN.
- Rejected scans have exactly status, valid:false, binding:false and no card, student, payment or tenant metadata.
- Final disposable ledger reconciliation: two synthetic payments and allocations totaling LKR 10200, three retained card versions (one active in the separate institute), two issuance audits, one replacement audit, one revocation audit, two payment audits and one cancellation audit. No scan-created business rows or audits. Verify original migrated CI database remains empty of card/payment records.

Earlier CARD-03.1 rollback regression still covers malformed/unknown tokens, wrong class/institute, non-covered dates, expired cards, cancelled/rescheduled/finalised sessions, inactive enrolment/student and permissions. PAY-04 concurrency regression remains enabled. These are SQL-level tests with simulated authenticated JWT claims, not live HTTP races or device/camera tests. Pre-merge and post-merge GitHub Actions runtime checks passed. No production deployment.

## Decisions and unresolved policy

Keep CARD-03.1 fail-closed immutable paid eligible_dates rule. A session moved to an uncovered local date remains OUTSIDE_COVERAGE until the business decides how to transfer entitlement, including reduced-fee obligations. Do not alter existing fees, extend card coverage automatically, or ask for a second payment based solely on this rejection. Same-date replacement can qualify if the selected session is current and all existing checks pass. No new time-window rule is imposed by this preview endpoint: the session_is_today flag is informational. Actual scan-to-attendance timing, late arrivals and permitted manual corrections need the ATT-02/ATT-04 policy. No optimistic or offline attendance write.

Prior authorization regression verifies live session expiry/deletion/banned user for payments and shared helper. New scan concurrency exercises deletion and expiry; additional hosted permission/lock/latency and rate-limit validation remain release gates. QR token is opaque but copyable; server eligibility is not proof of physical presence. Do not put raw tokens in logs or shared exports. Gateway logging and retention require a production review. Supabase current changelog unavailable via web; existing deployed APIs and schema used. No changes to SRS or external tracker.

Next CARD-03.3: guarded hosted integration collection and frontend contract; active synthetic fixtures will need explicit opt-in if no reusable eligible paid card exists. After acceptance, ATT-02 will implement atomic attendance recording, not a separate client-side update based on VALID.

## Verified completion — 2026-12-14

PR #70 merged at 53a6c5c950015bc347a1d904041ea89840dfd30d. Pre-merge SQL/repository CI 49262571292 / 49262571217 and post-merge 49263822798 / 49263822879 passed. All 33 repository migration filenames match the development database. Independently verified three retained cards (zero active), four payment transactions, five allocations, eight obligations, LKR 8400 cash and 352 audit events unchanged. Public validation RPC remains authenticated-only and private evaluator denied. Advisor findings unchanged: two private no-policy informational findings, 20 authenticated GraphQL discoverable tables, leaked-password protection disabled. No new migration or hosted writes. See [CARD-03.3 HTTP acceptance](card-03-http-tests.md).
