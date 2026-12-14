# ATT-04.4 — Finalization and correction concurrency

ATT-04.3 deployed to development as 20261214141138_att_04_attendance_corrections. This PR reconciles the exact migration filename and adds independent-connection CI regression, without a new schema migration or hosted business writes.

The standard-library Python runner uses a disposable att04_ci database cloned from the fully migrated cls02_ci database inside the GitHub Actions PostgreSQL service. Shared fixture SQL is guarded to allow only attendance CI clones; supplemental past-session fixtures permit only att04_ci. Actual pg_blocking_pids and idle-in-transaction markers establish ordering, not timing guesses.

## Coverage

- First finalization rolls back while another authorized actor waits. The waiting actor commits the sole closure; another blocked finalizer receives the exact committed ALREADY_FINALIZED result. Sequential replay also preserves original evidence.
- Independent institute finalizes while the first institute is locked.
- An incomplete privileged closure attempt fails at commit with the deferred FINALIZATION_ROSTER_INCOMPLETE constraint; session remains unfinalized.
- Paid coverage before closure qualifies for a later Present correction. Payment after original closure does not, even though current register payment status is PAID.
- Concurrent same-actor/same-key correction retry returns exactly one correction event. Stale version is rejected.
- Rollback of a correction permits a waiting authorized actor to commit the same next version.
- Waiting correction rechecks live authentication after lock acquisition; expired session denied.
- Forced correction audit constraint failure rolls back event; valid retry succeeds.
- Register read waiting for correction sees effective committed status, fixed roster and original evidence.
- Independent reconciliation: two payment headers/allocations LKR 4000, zero cards, two closures, three original Absents, three corrections, three absence audits, two closure audits, three correction audits, ten total audits and zero correction audit mismatches. Original attendance and closure JSON remain byte-for-byte equivalent as JSON text in the same database context.
- Clone dropped in finally; baseline tables verified empty.

## Gates and limitations

Pre-merge and post-merge CI Python compilation and runtime execution passed. Prior SQL regression covers both correction directions, request-key conflict, reasons, permission rejection, history pagination and exact audit rollback. The new suite does not simulate a concurrent permission grant/revoke or an actual end-time race; those remain additional coverage opportunities. No hosted concurrent HTTP, device or performance tests. Finalized-only correction, closure-time paid entitlement and provisional check-in timing are implementation policies to confirm before production. No notification integration. No changes to SRS or external tracker.

Next ATT-04.5: hosted sequential acceptance using retained ATT2 and ATT3 synthetic registers after their actual scheduled ends, explicit consent for immutable closures/absence/correction events, and frontend handoff. No new payments required if existing fixtures remain suitable. Verify actual state before creating the collection. No premature finalization or production rollout.

## Verified completion — 2026-12-14

PR #84 merged at 286bd9ff1185392b8758364e717a1752026aaf4d. Pre-merge SQL/repository CI 49306362611 / 49306362735 and post-merge 49306896333 / 49306896088 passed. All 40 migration filenames match development. Retained ATT2 QR and ATT3 manual registers remain unfinalized, with scheduled end 2026-12-14T18:15:00Z (23:45 Asia/Colombo). See [ATT-04.5 acceptance](att-04-http-tests.md). No hosted business writes.
