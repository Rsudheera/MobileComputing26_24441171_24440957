# PAY-05.3 — Payment backend closure and Flutter integration handoff

Status: backend development acceptance complete, documentation closure pending merge of this PR. Frontend integration and device acceptance pending. Owner: Ashen (backend); integration handoff to Ruwan (Flutter). English-only PDFs; Sinhala/Tamil embedded PDF fonts explicitly excluded by owner. Printable HTML fallback retained. MSG provider selection/live SMS remains deferred.

## Verified evidence — 2026-12-14
All five PAY-05 implementation/reconciliation/import-fix PRs independently verified merged, both workflows passed at PR head:

| Slice | PR | SQL regression / repository checks |
| --- | --- | --- |
| PAY-05.1 capture | #100 | 49346037062 / 49346037179 |
| PAY-05.1 deployment reconciliation | #101 | 49347125690 / 49347125717 |
| PAY-05.2 receipt documents | #102 | 49349873739 / 49349873762 |
| PAY-05.2 deployment reconciliation | #103 | 49351433699 / 49351433549 |
| PAY-05.2 Postman runtime auth correction | #104 | 49352625812 / 49352625859 |

Develop 06ad8fb8e980ead7da576f27e7ed0cb72344b8c8. All 53 migration versions/names match hosted development; none pending or extra. Capture migration 20261214172308 and document migration 20261214174227 deployed. payment-receipt Edge Function v1 ACTIVE, verify_jwt=true. Bundle SHA256 4dcef6fb737678a3e54071d7d872df8c758edc1781b5160247d44a136d8f90c1. Developer reports PAY-04.5 (32 requests), MSG-02.2 (28), MSG-03.3 (15), and corrected PAY-05.2 (29) Postman collections passed. Counts are collection request counts, not independently observed Runner assertion totals. No Runner export or visual PDF inspection supplied. Latest read-only hosted verification: 7 payment headers, 8 allocations, LKR 14400.00 collected and allocated, 411 audits, zero allocation-total or payment-audit mismatches; zero notification events/deliveries/dispatch attempts and enabled simulation schedules. No new financial records or production deployment. Automatic capture is verified by rollback and independent-session CI; hosted Postman recovery/document collections use historical synthetic receipts rather than new payments. No actual SMS.

## Current Flutter baseline and proposed work
Inspected develop: apps/mobile/lib/features/payments/data/monthly_fee_repository.dart implements policy and nonbinding preview; presentation contains monthly_fee_policy_section.dart and monthly_fee_preview_section.dart. Existing class fee configuration in features/classes/data/fee_repository.dart and presentation/fee_screen.dart. InstituteShell uses institute-scoped sources, context membershipId and hasPermission; InstituteDestination currently home/classes/students/scan/more, scan visible for attendance/payment permissions. No dedicated cash collection, history, recovery or receipt repository/screen in this tree. Coordinate navigation with Ruwan rather than add a conflicting route. Suggested slices below are proposed, not existing tracker IDs. Add typed interfaces with fake sources and tests in existing Flutter feature structure. Gate entry by PAYMENT_RECORD (owner included); server checks remain authoritative. No new direct table grants.

| Proposed slice | Scope | Priority |
| --- | --- | --- |
| FE-PAY-A | Ledger list, actual balance/filter/cursor, student selection | High |
| FE-PAY-B | Nonbinding quote and online full-cash confirmation, protected persistent intent, recovery | High |
| FE-PAY-C | Payment history and authorized itemized receipt details | High |
| FE-PAY-D | English PDF download, explicit print/share, HTML fallback, safe errors | High |
| FE-PAY-E | Widget, integration, security/storage and real-device acceptance | High |

## Integration API map
All RPCs use signed-in user's JWT with configured publishable key; no service-role key. Existing backend docs are canonical for argument/response details.

| User action | Endpoint | Important contract |
| --- | --- | --- |
| View fees | list_fee_obligations | PAYMENT_ALLOCATIONS balance_basis; PAID/UNPAID/ZERO_FEE, paid/outstanding; period/student/class filters; paired after_due_date/after_id |
| Preview cash | preview_cash_payment | READY, binding false, 1–50 distinct positive unpaid obligations, one student, authoritative total |
| Record | record_cash_payment | Exact confirmed amount and original UUID; CREATED or EXISTING with transaction and allocations |
| Recover | recover_cash_payment | Original collector and full original intent; COMMITTED or NOT_FOUND |
| History | list_payment_transactions | Local dates start inclusive/end exclusive, <=366 days; paired after_collected_at/after_id; whole-filter summary |
| Details | get_payment_details | Exactly one transaction UUID or receipt number; current directory names, immutable amounts |
| Document data | get_payment_receipt_document | Minimized exact decimal strings, local timestamp/timezone, inclusive period end; schema_version 1 |
| Download | POST /functions/v1/payment-receipt | PDF or HTML attachment; JWT and publishable key; no public storage |

References: [ledger](ledger-balances.md), [outstanding fee arguments](outstanding-fees.md), [preview](cash-settlement-validation.md), [cash writer](cash-payment-api.md), [recovery](payment-recovery.md), [history](payment-history.md), [document contract](payment-receipt-document.md), [notification capture](payment-notification-integration.md), [reliability](payment-reliability-handoff.md). Billing-period totals differ from cash collected by collection date. Never mark unissued obligation as zero due, or zero-fee as cash paid. Display local date/time and LKR with exact decimal/minor-unit arithmetic, no binary floating-point calculations for monetary intent. Use only positive UNPAID selection, one student per payment. Refresh after successful commit and reset cursors. No partial/overpayments, refunds, offline recording or automatic sync of financial writes.

## Durable intent and recovery
Persist BEFORE submission: institute ID, original collector membership ID, student ID, sorted unique obligation IDs, exact minor-unit amount, normalized reference (trim, empty to null), stable UUID, state. Protected local storage; never persist password/JWT in intent; unresolved records remain inaccessible to other accounts/tenants. PREPARED -> SUBMITTED -> CONFIRMED only on committed response CREATED/EXISTING, or recover COMMITTED. Transport loss/timeout/ambiguous commit -> UNKNOWN -> RECOVERING. NOT_FOUND is a point-in-time observation, not proof that cash was not collected or that a delayed request cannot arrive. Keep original intent unresolved; explicitly reconfirm same already-collected cash intent before identical retry with same UUID. Do not request cash again or automatically generate a fresh key. Conflicting payload/actor, permission loss or another collector settling a fee -> authorized manual reconciliation, no blind new cash attempt. Prevent repeated taps and stale results on context change. No optimistic paid status.

## Receipt API and download handling
Once committed or from authorized history, invoke POST /functions/v1/payment-receipt. Use configured project URL, user Authorization Bearer access token, apikey publishable key, Content-Type application/json. Example (placeholders only):
```json
{"institute_id":"<current-institute-uuid>","transaction_id":"<confirmed-transaction-uuid>","format":"pdf"}
```
Or receipt_number instead of transaction_id, never both. For HTML request format html. Default pdf. No token or identifiers in public sharing URL. Response 200 with application/pdf or text/html, attachment filename original RCPT-<32 uppercase hex>.pdf/.html, private no-store. Use binary response handling, validate status, content type, filename pattern and PDF signature before opening/saving. Do not parse PDF as JSON or blindly save a JSON error as PDF. Capture current account/institute/membership and request generation before async download; recheck before display/save/share, discard stale results. Do not persist files automatically; use protected temp storage, clean up on dismissal/logout and avoid logs. Explicit user action for save/print/share; warn that externally saved/shared files cannot be revoked. Do not provide public receipt links. Coordinate platform-specific file/print/share dependencies and permissions with Ruwan; this handoff does not add dependencies or mobile code. PDF is English A4; no Sinhala/Tamil font work required. If a directory name is outside supported characters, 422 -> offer escaped script-free HTML print alternative (system fonts), never silently alter name. Current institute/student/class labels are directory values, not historic snapshots. Receipt is not SMS confirmation.

| Status/error | UI response |
| --- | --- |
| 400 INVALID_REQUEST | Correct selection/format; do not create another payment |
| 401 AUTH_REQUIRED | Reauthenticate; preserve confirmed receipt / unresolved intent |
| 403 ACCESS_DENIED | Refresh permission/context; no download |
| 404 RECEIPT_NOT_FOUND | Not available in selected institute; refresh history |
| 409 RECEIPT_LEDGER_INCONSISTENT | Stop receipt generation; report for authorized reconciliation |
| 422 PDF_TEXT_UNSUPPORTED_USE_HTML | Offer printable HTML, not alternate payment |
| 503 RECEIPT_UNAVAILABLE / transport | Retry receipt read only; do not replay payment |

Payment creation errors: 42501 invalid permission/session; 22023 INVALID_PAYMENT_SELECTION, INVALID_CASH_AMOUNT, PAYMENT_AMOUNT_MISMATCH or PAYMENT_REQUEST_CONFLICT; 23505 OBLIGATION_ALREADY_SETTLED; 23514 PAYMENT_ALLOCATION_TOTAL_MISMATCH. Reconcile per cash/recovery docs. Do not infer transaction failure from a failed PDF download or SMS delivery. Notification capture is atomic with newly created payment; unexpected capture storage failure rolls back source transaction, expected recipient/render failure records failed intent without invalidating payment. Later delivery failure never undoes payment. Legacy receipt replay does not backfill notifications. Provider remains disabled.

## Frontend acceptance checklist (not yet performed)
- Ledger loading/empty/error, actual paid vs unpaid vs zero, exact totals, filters and cursor reset, institute timezone and local date boundaries.
- Owner/delegated staff vs restricted/revoked user, foreign institute, switch account/tenant mid-request, archived student history.
- Single/multi-obligation quote and record; mismatched/stale quote, duplicate taps and settled selection rejected safely.
- Lost response after commit, rollback before commit, app restart, permission loss, same-key conflict, recovery same collector; no duplicate cash or optimistic update.
- Receipt PDF from confirmed payment and history, verify original receipt number, current labels, exact amounts, inclusive fee period, filename, multipage A4 legibility, PDF print/download on target devices. HTML fallback, error statuses and stale download discard; temp files cleared; no unintended sharing.
- Ensure receipt failure and disabled/failed SMS do not trigger new payment. Confirm no offline payment writer. Run flutter analyze and flutter test, integration tests with synthetic development accounts/fixtures approved by owner; never use real cash for tests. Actual HTTP concurrency/load, production security review, device protected storage and live provider acceptance remain release gates.

## Hosted regression and next work
Current corrected collection: [PAY-05.2 runtime auth](../supabase/tests/postman/pay-05-receipt-document.postman_collection.json), 29 requests, existing development environment and payReceiptDeploymentConfirmed=YES. No saved Authorization headers; pre-request scripts inject runtime tokens. No new fixture writes. No need to rerun solely for documentation. Backend scope closed after this PR merges; PAY-05 tracker row covers frontend as well and must not be marked fully Done. No new migration, Edge Function release, frontend change, email send or external tracker edit in this PR. Next proposed backend task ATT-05 attendance notification integration, then SCH session-change triggers and REP reporting; verify current tracker/branches and coordinate before starting. MSG real provider/callbacks/live delivery deferred. Visual PDF review, UI implementation and production acceptance are not claimed complete.
