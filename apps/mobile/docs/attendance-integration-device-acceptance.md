# MOB-15.6 — Attendance Integration & Device Acceptance

**Status: NOT ACCEPTED.** This document describes testing that must be performed, not completed tests. No Android camera, hosted Supabase acceptance or Postman runs have been executed by the author.

## Prerequisites and safety

Use the **development Supabase project only** with explicitly approved synthetic student, institute, class, card and session records. Verify ATT-02, ATT-03, ATT-04 migrations are deployed. Test with an ATTENDANCE_RECORD staff account, a PAYMENT_RECORD-only denied-access account, and two isolated institutes. Never print or commit real QR tokens, JWTs, card PDFs or personal data.

Finalization creates lasting Absent records and backend audit/notification-capture events. The session must actually have taken place and ended; do not finalize a real or merely scheduled session for testing. Use approved isolated synthetic fixtures and verify no real guardian SMS is configured to dispatch.

## Commands (from repository root)

```powershell
git fetch origin
git switch feature/MOB-15.6-attendance-integration-acceptance
cd apps/mobile
flutter --version
flutter pub get
flutter analyze
flutter test test/attendance_workflow_integration_test.dart
flutter test
flutter devices
flutter run
```

The GitHub Repository checks workflow pins Flutter 3.47.7 and already runs flutter analyze and flutter test on pull requests. The new widget integration tests are automatically included; they share an in-memory fake backend and perform **no hosted writes**. They do not substitute for Android camera or database permission testing.

## Device and hosted acceptance matrix

Fill PASS / FAIL / BLOCKED and a redacted evidence link for every case. All results below are intentionally NOT RUN.

| ID | Scenario | Required result | Result |
| --- | --- | --- | --- |
| ATT-MOB-01 | Preview QR with record mode off | Valid eligibility preview, no Present row | NOT RUN |
| ATT-MOB-02 | Confirm recording with valid current paid QR | One server RECORDED, register shows original Present | NOT RUN |
| ATT-MOB-03 | Re-scan same valid QR | ALREADY_MARKED, unchanged original ID/time/method/audit count | NOT RUN |
| ATT-MOB-04 | Invalid/replaced/revoked/wrong-class/wrong-institute QR | Rejected without Present or student PII | NOT RUN |
| ATT-MOB-05 | Drop network after QR submission | Unknown outcome, reconcile register, no optimistic Present | NOT RUN |
| ATT-MOB-06 | Register search/refresh | Attendance distinct from current PAID/UNPAID/ZERO_FEE/NOT_GENERATED, whole-roster totals preserved | NOT RUN |
| ATT-MOB-07 | More than 50 students | Search, keyset Load more, no duplicate IDs, correct totals | NOT RUN |
| ATT-MOB-08 | Manual Present on paid, date-covered student | Student identity, audited reason, confirmation, MANUAL_ROSTER with no card | NOT RUN |
| ATT-MOB-09 | Manual on unpaid/zero fee/unbilled/out-of-coverage/closed session | No Present and no fee/card override | NOT RUN |
| ATT-MOB-10 | Finalization on future, cancelled or rescheduled session | Denied/nonwriting, never automatic Absent | NOT RUN |
| ATT-MOB-11 | Preview ended genuinely held synthetic session | Full unfiltered roster, proposed Absents, both attestations and final dialog; preview/cancel read-only | NOT RUN |
| ATT-MOB-12 | Confirm approved held synthetic session | Atomic FINALIZED; correct Absent/FINALIZATION rows, immutable original Present, audits | NOT RUN |
| ATT-MOB-13 | Revisit previously finalized session | ALREADY_FINALIZED, original closure counts, no new absent/audits | NOT RUN |
| ATT-MOB-14 | Change roster between preview and commit | PREVIEW_CHANGED, new preview/review required, no partial closure | NOT RUN |
| ATT-MOB-15 | PRESENT to ABSENT correction | Required reason and confirmation, CORRECTED, effective status changed, original preserved | NOT RUN |
| ATT-MOB-16 | ABSENT to PRESENT correction | Only permitted with obligation fully paid by original closure; current paid label insufficient | NOT RUN |
| ATT-MOB-17 | Correction version conflicts, identical request replay and paging | VERSION_CHANGED requires new review; EXISTING no duplicate; paginated history ordered | NOT RUN |
| ATT-MOB-18 | Network cut after correction; app restart | Encrypted exact pending UUID/payload survives; deliberate identical retry, not a new event | NOT RUN |
| ATT-MOB-19 | Payment-only staff, revoked attendance permission, cross-institute | Permission denied and no tenant data leakage | NOT RUN |
| ATT-MOB-20 | Background, account/institute/session switch while in flight | Stale UI results discarded, roster cleared, correct tenant isolation | NOT RUN |
| ATT-MOB-21 | Observe cards, payments, notifications and audits | No unintended fee/card mutations or direct app SMS; backend notifications respect policies | NOT RUN |
| ATT-MOB-22 | CI and physical device | Green analyzer/full tests/PR CI, Android QR camera and attendance flow accepted | NOT RUN |

## Synthetic fixture plan

- **Session A (today, open SCHEDULED)**: valid paid card, paid no-card student, unpaid/unbilled student, revoked/replaced token. Use for real-time QR and manual check-in.
- **Session B (past, ended and explicitly confirmed held)**: at least one existing Present and one date-effective Not marked. Review and finalize once, with explicit approval for synthetic absent writes. Include unpaid/unbilled student to test denominator independent of payment.
- **Session C (protected finalized)**: paid by closure correction target, plus unpaid-at-closure negative target. Test both correction directions, history, stale version and identical-key replay.
- **Session D (future/cancelled/rescheduled)**: negative check-in/finalization without writes.
- **Session E (51+ date-effective students)**: pagination, search, refresh only.

## Evidence report for PR comments

```text
MOB-15.6 acceptance date:
Commit SHA:
Flutter / Dart version:
Android device / OS:
Development project alias (nonsecret):
CI run URL:
flutter analyze / flutter test:
Integration widget tests:
Physical QR camera test:
PASS IDs:
FAIL/BLOCKED IDs with issue links:
Postman/hosted audit evidence (redacted):
Permission/tenant isolation:
Notification consent and no-direct-SMS checks:
Tester / reviewer:
Production-policy approvals still outstanding:
```

## Completion gate

MOB-15.6 remains **IN PROGRESS** until both automation and real device/hosted acceptance are evidenced. Green CI or merging this test-only PR alone does not mean device acceptance passed. Record explicit business approval for provisional same-day check-in timing, date-effective unpaid-student Absent marking on a confirmed held session, and paid-by-closure correction eligibility before production release.
