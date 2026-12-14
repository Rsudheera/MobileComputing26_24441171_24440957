# PAY-04.6 — Payment reliability acceptance and frontend handoff

## Development verification — 2026-12-14

| Slice | Evidence |
|---|---|
| PAY-04.1–04.2 | PR #59 merged 6a2474f15e02bfe5a4168cb84689878db29516e9; independent-session concurrency tests passed CI |
| PAY-04.3 | PR #60 merged; post-lock authorization hardening deployed 20261214071016_pay_04_post_lock_authorization |
| PAY-04.4 | PR #61 merged; read-only recovery deployed 20261214072226_pay_04_payment_recovery; concurrent recovery tests passed CI |
| PAY-04.5 | PR #62 merged; 32-request hosted acceptance collection; PR #63 import correction CI passed, awaiting merge; developer reports all Postman tests passed |
| PAY-04.6 | This verification and frontend handoff; documentation only, pending merge |

PR #62 post-merge SQL/repository CI 49235560049 / 49235560050 succeeded. PR #63 pre-merge SQL/repository CI 49236766484 / 49236766548 succeeded. At verification #63 was not merged and no post-merge run was available. Do not claim its final merge or CI without checking. The developer reports all Postman tests passed after the corrected collection was provided; the exact executed assertion count and final Runner export were not supplied. No rerun required merely for a count.

## Independent database verification

All 29 migration filenames in develop match hosted development history. Read-only inspection confirms:

| Metric | Before recovery testing | After |
|---|---:|---:|
| Payment headers | 3 | 3 |
| Allocations | 4 | 4 |
| Cash recorded (LKR) | 6400 | 6400 |
| Amount allocated (LKR) | 6400 | 6400 |
| Fee obligations | 6 | 6 |
| Business audit events | 330 | 330 |

Three payment recording audits; zero mismatched header/allocation totals and zero missing or duplicate recording audits. Recovery public wrapper is SECURITY INVOKER; authenticated execute enabled, anonymous execute denied. Prior ledger includes four settled PAY3 synthetic obligations and two separate PAY-02 fixtures. No new financial rows, production change or schema migration needed in this documentation PR. Advisor findings remain unchanged: one registration no-policy informational finding, 20 authenticated GraphQL discoverable tables, leaked-password protection disabled.

## Frontend handoff

See [payment frontend handoff](payment-frontend-handoff.md) and [recovery API](payment-recovery.md). Add recover_cash_payment to the typed repository beside record_cash_payment. The same authenticated collector and exact original intent are required: institute, student, sorted distinct obligation IDs, request UUID, exact confirmed amount and normalized optional reference. Use user JWT with publishable key; never service credentials. Persist intent before initial request, with protected local storage scoped to institute and collector membership. Never persist passwords or JWTs in payment intent. Persist state and original receipt so restart or lost response does not lose intent. Use integer minor units or a decimal-safe representation. State model: PREPARED -> SUBMITTED -> CONFIRMED; ambiguous transport outcome -> UNKNOWN -> RECOVERING. On recovery COMMITTED, retain original transaction/receipt and refresh ledger. On NOT_FOUND, keep original intent unresolved; this is a point-in-time observation, not proof no physical cash was collected. Only explicitly reconfirm the same cash intent before resubmitting the identical record request with the original UUID. Never ask for cash again merely because of timeout. No automatic financial recording on reconnect. Prevent duplicate taps, context changes from reusing keys, and silent replacement of an uncertain intent. For conflict or permission loss, require authorized reconciliation; do not leak another collector's intent. Handle timeout/lock errors as uncertain rather than definite failure. Keep protected unresolved records through app restart and logout, inaccessible to another user or tenant. A new valid session of the same authorized collector may recover the intent.

### Device acceptance criteria (frontend pending)

- Successful online full cash recording, stable receipt and refreshed balances.
- Duplicate taps and exact replay return one logical payment.
- Disconnect after submit, including response loss after commit: recover without new payment.
- Disconnect before commit or rolled-back attempt: NOT_FOUND, explicit same-intent retry only.
- App restart with unresolved intent: recover using original UUID and payload.
- Tenant/account switch, revoked permission/session, conflicting payload, another collector settling an obligation: safe error and manual reconciliation; never duplicate cash.
- No optimistic paid status, offline recording or auto-retry that changes key.
- Flutter analyze, tests, protected storage review and real device acceptance.

## Closure and next work

PAY-04 backend implementation and planned database concurrency/hosted sequential recovery acceptance are complete subject to merging PR #63 and this documentation PR. Independent SQL connections exercised actual contention, rollback and post-lock session changes; they use simulated JWT claims. Postman tests exercise the hosted recovery API against existing synthetic records and do not simulate concurrent HTTP writes or lost packets. Hosted concurrent HTTP/load testing and Flutter persistence/device acceptance remain release gates, as do outstanding security advisor findings. No claim of production readiness. No offline cash collection. Next planned payment task is PAY-05 receipt UI/document generation and delivery, coordinated with frontend and notification work; verify tracker/dependencies before implementing. Existing receipt lookup is not a PDF, public link or delivery mechanism. SRS and external tracker unchanged.
