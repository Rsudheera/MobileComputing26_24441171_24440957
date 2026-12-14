# ATT-02.3 — Concurrent attendance recording and duplicate protection

ATT-02.2 is deployed to development as 20261214121706_att_02_card_attendance_api. This PR reconciles the exact migration filename and adds isolated independent-connection CI tests; no new schema or hosted business writes.

## Contract

The writer acquires the same institute lock as card issuance/replacement/revocation and class/people operations, then rechecks live session authorization and exact current QR eligibility. Under READ COMMITTED a competing recorder for the same student/session sees the committed original or can create the record after rollback. The database unique key is the last line of defense. An eligible current replacement token returns ALREADY_MARKED and preserves the original card ID, timestamp, method and recorder; an invalid old or revoked token is rejected before historical lookup. A valid preview does not record attendance. Client transport failure is unknown; retry same context and token while eligible, never optimistically display Present. A future authorized register read is needed when the token no longer validates. No duplicate attendance or attendance audit on retries. Optional notifications are a separate not-yet-implemented integration.

## New regression

Standard-library Python runner uses independent authenticated psql connections in a disposable clone att02_ci of the migrated CI database, with actual pg_blocking_pids and idle-in-transaction barriers rather than sleep-only assumptions. Three synthetic positive fee obligations for current-day check-in in two institutes are paid and cards issued via real RPCs. The current-day session fixture runs from local midnight until just before the next midnight; as with earlier timing tests, a run crossing institute-local midnight can fail and should be rerun in CI, not hosted. No real credentials, payments or tokens. Raw synthetic token responses are kept only in process memory, not printed.

- Concurrent owner QR_SCAN and attendance-only staff TOKEN_INPUT: one RECORDED, one ALREADY_MARKED with identical original row. Another institute actually records independently while institute A is locked.
- First writer rolls back: waiting staff creates exactly one committed record, with its own method and recorder; rolled-back record absent.
- Replacement rollback: original token remains eligible and duplicate response unchanged. Replacement commit: waiting old token rejected, new token returns original attendance with historical card ID.
- Expired or deleted auth session while waiting: 42501 before any duplicate read; session restored only in disposable test.
- Revocation commits while waiting: old token rejected with minimal status-only response, no historical attendance disclosed.
- Exact reconciliation: three payment headers and allocations totaling LKR 13000; four card versions (two active), three attendance rows and exactly three matching RECORD_CARD_ATTENDANCE audits, 11 total audits. No extra attendance or payment on retry. Drop clone in finally and verify baseline attendance, card and payment tables remain empty.

Existing rollback SQL suites still cover audit-failure atomicity, restricted staff, revoked permission validation in shared authorization/card tests, malformed tokens, cancelled/finalized sessions, future-day rejection, tenant and coverage checks. This new independent-session suite focuses on card lifecycle, duplicate writes and auth-session changes; it does not add a dedicated concurrent permission-grant mutation race, check-in cutoff boundary race or hosted concurrency test. Pre-merge and post-merge CI passed; Python syntax compile is wired into GitHub Actions. Existing payment and QR concurrency suites remain enabled.

## Remaining decisions and gates

Provisional development timing remains same institute-local session date, SCHEDULED and before ends_at, including same-day early arrivals. No change to timing policy here; owner approval and exact early/late cutoff/exception policy still required before real rollout. ATT-02.4 hosted acceptance needs explicit synthetic immutable fixture consent and a valid current-day session window; existing archived/revoked cards are unsuitable. ATT-03 register/manual attendance, ATT-04 finalisation/absence/corrections, ATT-05 optional guardian notification outbox and deduplication, offline/device testing and log retention/rate limits remain pending. No production change, SRS or external tracker edits. Current Supabase changelog unavailable via disabled web; no new Supabase feature or schema introduced.

## Verified completion — 2026-12-14

PR #74 merged at f7fb59f17cbe73d1df28d614a7ed7eb272b553c5. Pre-merge SQL/repository CI 49284736503 / 49284736508 and post-merge 49285077455 / 49285077460 passed. All 35 repository migration filenames match development. Read-only verification: zero attendance rows, five retired cards (zero active), five payment headers, six allocations, nine obligations, LKR 10400 cash and 377 audits unchanged. Public recording RPC authenticated execute true, anon false. Advisor findings unchanged (three private RLS-without-policy informational findings, 20 authenticated GraphQL discoverable tables, leaked-password protection disabled). No new migration or hosted writes. See [ATT-02.4 HTTP acceptance](att-02-http-tests.md).
