# CARD-02.2 — Authorized initial class card issuance

Candidate 20261214081000_card_02_initial_issuance.sql; deployed to development with client execution disabled. SRS section 8 CARD-01–04 and AC-04/06 require the six card fields, opaque token, full-payment entitlement, lifecycle and safe replacement. This slice implements the issuance logic but intentionally does **not** grant client EXECUTE until lifecycle and token loss recovery are ready. No automatic card activation in the cash writer yet. Payment recording remains independent of card delivery.

## Planned endpoint

POST /rest/v1/rpc/issue_class_card with target_institute_id and target_obligation_id. The future authenticated wrapper will invoke the private definer, which checks live session and PAYMENT_RECORD permission via lock_people_actor, including post-lock checks. Current public wrapper and private issuer execute are revoked for anon, authenticated and PUBLIC. Only privileged CI exercises logic using simulated user claims. No client can issue a card in this migration.

Within institute lock, look up an obligation scoped to institute, verify positive immutable full allocation and associated payment header, require active student, unarchived class, nonexpired period and at least one remaining fee-covered date with date-effective enrolment. A future covered date may qualify; this does not make a card valid before its coverage begins. Historical paid periods do not imply current eligibility. Zero fee entitlement policy remains pending, not implicitly waived. Current phase uses paid obligation identity rather than a single enrolment ID because a monthly snapshot can span adjacent enrolments.

| Outcome | Meaning |
|---|---|
| CREATED | Initial immutable card row and one issuance audit committed; raw QR token returned once |
| EXISTING | Same card ID, no new audit or payment; qr_token null, never return or reconstruct original plaintext |
| 22023 CARD_OBLIGATION_NOT_FOUND | Missing or other-tenant obligation |
| 22023 CARD_PAYMENT_REQUIRED | No positive full settlement |
| 22023 CARD_COVERAGE_INACTIVE | Archived student/class, elapsed period or no remaining date-effective coverage |
| 42501 | Unauthorized institute, session or permission |

Response: status, card_id, obligation_id, student_id, student_code (display ID), student_name, class_id, class_name, teacher_names, teacher_assignment_date, payment_completion_at, payment_completion_date (in institute timezone), period_start/end (half-open), issued_at, qr_token. Teacher names reflect active assignments on first remaining covered date, sorted by name and ID, and are an array (empty if none assigned); no contact details. Student/class/teacher display names are current directory values, not a historical artifact snapshot. Future artifact delivery must define secure persistence/rendering and not present an empty teacher list as a complete card. Payment date comes from immutable collected_at. Fee coverage is not inferred solely from a paid header.

## One-time token and lifecycle boundary

Raw token exists only in the CREATED response; database stores SHA-256 digest. No token or digest in issuance audit. A lost response cannot be recovered from hash. Subsequent exact requests return metadata only while eligibility remains valid. Do not generate a second token automatically, store it in app logs, or request payment again. The next lifecycle slice must support explicit audited replacement invalidating old token and retaining scan history, revocation, expiry and correct authorization before exposing issuance. Secure private card file storage, permitted email/download/share and provider delivery are separate; no public download links. QR is not a login credential. Do not enable scan or attendance recording before CARD-03/ATT-02. CARD-01 automatic entitlement activation on payment and actual artifact delivery remain incomplete; evaluate atomic entitlement materialization versus asynchronous issuance and recovery in subsequent slices.

## Regression and verification

Rollback-only SQL CI uses actual record_cash_payment and future synthetic fee coverage, tests paid/unpaid/zero/foreign obligation and missing/archived enrolment eligibility, assigned teacher names, local payment date, one-time token hash, idempotent metadata, owner/delegated staff authorization, restricted/invalid sessions, private audit without token, no additional payment writes, and client execution gate. Does not demonstrate hosted client issuance, lost-response replacement, expiration scan validation or artifact delivery. Pre-merge and post-merge CI passed. No new hosted card or payment records, no production changes. External tracker remains unchanged. Supabase changelog unavailable via web; connected RLS documentation consulted. Review/merge before deployment.

## Verified development deployment — 2026-12-14

PR #66 merged at 9f0c3d0aade73d6e4a2ec96b8b83f7082b1df8ee. Pre-merge SQL/repository CI 49239623250 / 49239623261 and post-merge 49241615534 / 49241615553 passed. Exact tested blob 977d57298fe96e9f49acf099526f85641fb05633 applied as 20261214092349_card_02_initial_issuance; filename reconciled unchanged. Both authenticated and anonymous execution remained denied. Zero card records, three payments, four allocations, six obligations, 330 audit events unchanged. Advisor findings unchanged: two intentional RLS no-policy informational findings, 20 authenticated GraphQL discoverable tables, leaked-password protection disabled. No hosted card issuance or financial writes. See [CARD-02.3 lifecycle successor](card-lifecycle.md) for the candidate authenticated API and replacement/revocation contract.
