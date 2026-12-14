# ATT-03.3 — Manual and QR concurrency

ATT-03.2 deployed to development as 20261214130251_att_03_manual_attendance. This PR reconciles that exact migration filename and adds independent-connection CI regression tests. No new schema or hosted business writes.

## Concurrency contract

Both record_card_attendance and record_manual_attendance use the same institute lock, live ATTENDANCE_RECORD authorization, positive fully settled obligation and date-effective coverage checks. The unique institute/session/student key prevents duplicate records. The first committed Present and matching audit are authoritative regardless of recording method or actor. A second eligible request returns ALREADY_MARKED with the original row, not a new method, card reference, timestamp, recorder or reason. A revoked token still rejects QR recording; manual roster recording uses paid entitlement rather than token state. Manual reasons remain audit-only. Physical identity verification is a staff responsibility. There is no fee override, card reactivation, offline write or notification event in this slice.

## Independent-session regression

The standard-library Python runner uses the established CI Postgres container and a disposable att03_ci clone. Shared fixture SQL permits only att02_ci or att03_ci, creates current-day paid coverage in two institutes; no real records. Actual pg_blocking_pids and idle-in-transaction markers establish ordering. Test cases:

- Unpaid manual request returns PAYMENT_REQUIRED.
- Owner QR commit while staff manual request waits: one RECORDED, one ALREADY_MARKED, exact original QR card and recorder.
- Independent institute B records manual attendance with a paid obligation and no issued card while A holds its lock.
- Manual rollback allows waiting QR to create; roll back both to prove no retained row/audit.
- Forced audit check-constraint failure rolls back the manual row; subsequent normal recording succeeds.
- Staff manual commit while owner QR waits: original cardless MANUAL_ROSTER row retained, exact original recorder and method.
- QR card revocation while manual duplicate waits: manual returns existing paid attendance, revoked QR token rejects.
- Waiting manual request with expired auth session denied after lock release.
- Authorized register read waits for the shared lock and shows exact committed methods/card references and separate PAID statuses.
- Reconcile three payment headers/allocations totalling LKR 13000, two card versions (one active), three attendance rows (one QR and two manual), one QR audit, two manual audits with exact original reasons, nine total audits, no mismatches. Drop clone in finally and assert baseline attendance/cards/payments remain empty.

The previous ATT-03.2 rollback test covers permission revocation, unknown/foreign students, zero/unpaid/unbilled obligations, wrong sessions and sequential cross-method retries. Earlier QR concurrency and payment suites remain enabled. Pre-merge and post-merge CI passed; compile and execution wired in GitHub Actions. No dedicated concurrent grant-revocation or elapsed timing-boundary tests added here; no HTTP concurrency/device tests. Current-day fixtures may fail if the suite crosses local midnight. The provisional development check-in policy remains unchanged and must be agreed before rollout. Current Supabase changelog inaccessible because web disabled; no new Supabase feature or schema introduced.

Next ATT-03.4: hosted acceptance and frontend handoff. Reuse existing retained synthetic attendance for read-only register verification where suitable. Positive new manual/QR recording needs explicit consent for any new permanent fixtures. ATT-04 finalization, absence and audited correction, notification outbox/deduplication, offline and device acceptance remain separate. No production changes or SRS/tracker edits.

## Verified completion — 2026-12-14

PR #79 merged at 132194e119caff9050b4307619c40dd3d02033a2. Pre-merge SQL/repository CI 49292942443 / 49292942398 and post-merge 49293302737 / 49293301972 passed. All 37 repository migration filenames match development. One attendance row, seven retired cards, six payment headers, seven allocations, ten obligations, LKR 12400 and 391 audits unchanged. No new migration or hosted business writes. See [ATT-03.4 HTTP acceptance](att-03-http-tests.md).
