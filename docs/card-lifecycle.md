# CARD-02.3 — Card lifecycle, replacement, revocation and expiry

Candidate migration 20261214093000_card_02_lifecycle.sql. Deployed to development. The SRS CARD-03, AC-06, REP-05 and NFR-02 require Active, Expired, Revoked and Replaced states, retained historical attendance, token invalidation on replacement and audited changes without additional payments. This slice implements lifecycle storage and authorized APIs; scanner enforcement, scan history, card file generation and delivery are still separate tasks.

## Private record invariants

Each paid obligation may have many retained card versions, but at most one stored ACTIVE version. Version 1 has no predecessor. Version n+1 must point to the replaced version n of the same institute and obligation, with a unique predecessor link. All version identities, digests, issuer and issuance timestamps remain immutable. A terminal transition records closure timestamp, actor and reason. A replacement must create its linked successor in the same transaction (deferred constraint). Revocation is terminal; no implicit regeneration of a revoked entitlement or reopening of a retired token. Delete and truncate remain blocked. The original positive full-allocation FK and unique digest remain; RLS with no direct client table access remains. No plaintext token storage. Retained historical IDs can serve as foreign keys for future attendance records. No existing attendance data is changed; attendance recording is not yet implemented.

The effective status is REPLACED or REVOKED if explicitly closed; otherwise EXPIRED when the institute-local date reaches the exclusive fee period end, ACTIVE otherwise. No scheduler or status mutation is required for expiration. ACTIVE is lifecycle state, not permission to scan outside covered dates, before the period starts, for another class or for an ineligible enrolment. CARD-03 must use the shared status helper and enforce session-level validation. At present no scanner exists, so invalidation is represented in backend lifecycle state, not proven by a scanning test.

## Authenticated development RPCs

All endpoints use the signed-in user JWT and publishable key. The existing live-session, post-lock authorization and institute serialization via lock_people_actor(PAYMENT_RECORD) is used. Owner administrators and staff delegated PAYMENT_RECORD can manage cards; no new permission code or student/teacher accounts. Public wrappers are invoker and privileged implementations remain in app_private with empty search_path. Anonymous execute is denied; direct token table and helper access remain denied. This migration enables authenticated execution for development acceptance; mobile release remains gated until lifecycle acceptance, session validation and secure artifact delivery.

### issue_class_card

Unchanged inputs target_institute_id and target_obligation_id. Same positive full-allocation and coverage checks as CARD-02.2. Returns CREATED with raw token once, or EXISTING with latest version metadata, including a terminal status if revoked, and qr_token null. When eligibility is no longer met the issuance API rejects; use history to reconcile. No automatic new card on duplicate requests, no extra payment. Existing issuance metadata now includes version, replaces_card_id, card_status, closure metadata and original six card fields. Student/teacher display names remain current directory values. Empty teacher_names is possible; do not render an incomplete artifact as a complete card.

### change_class_card

```json
{"target_institute_id":"<uuid>","target_card_id":"<uuid>","operation":"REPLACE","reason_code":"LOST"}
```

REPLACE reason codes: LOST, COMPROMISED, DAMAGED, DELIVERY_FAILED. REVOKE reason codes: LOST, COMPROMISED, ADMIN_CANCELLED. Structured codes rather than free text reduce accidental token disclosure in audit. ADMIN_CANCELLED invalidates a card only, not a fee or payment. Replacement requires ACTIVE lifecycle and remaining eligible coverage; an expired or revoked card is not replaced. Revocation is allowed on a currently ACTIVE lifecycle card even if student coverage has ended early, provided the period itself is not expired. No refund/reversal or additional fee. Both operations are atomic and audited. REPLACE returns status REPLACED, successor card_id, card_status ACTIVE, version, predecessor, current display metadata and one-time qr_token. REVOKE returns status REVOKED and safe metadata with qr_token null.

Exact same operation/reason retry against the original closed card returns EXISTING and the same immediate successor (for replacement) or revoked card. qr_token null, no extra rotation or audit. The returned successor may itself now be REPLACED or REVOKED. Different operation/reason on a terminal card fails CARD_NOT_ACTIVE. Do not blindly replace a newer card after a timeout: consult history and explicitly confirm a new replacement for lost delivery. No raw token can be recovered from its digest.

### get_class_card_history

Inputs target_institute_id, target_obligation_id, optional before_version and page_size (1–100, default 50). Returns period_end, as_of_date, items newest version first, has_more and next_before_version. Each item contains card_id, obligation_id, version, replaces_card_id, card_status, issued_at, closed_at and close_reason. No token/digest or contact details. History remains accessible for expired, revoked and archived records to authorized staff. Missing/foreign obligation or card returns the same not-found error as an unknown ID. Permission errors 42501; invalid operation or eligibility errors 22023 with relevant detail. No history read creates an audit or payment.

## Audit and tests

One ISSUE_CLASS_CARD, REPLACE_CLASS_CARD or REVOKE_CLASS_CARD audit per actual operation; before/after safe metadata only. Replays do not add audits. Rollback regression uses real payment writer and authenticated simulated claims, checks initial issue, two replacements, stale retry, terminal revoke, expired historical fixture, pagination, no token/digest leak in history/audit, retained old digests, immutable historical records and rejection of replacement without successor, cross-tenant and revoked staff access, no payment duplication and fixture rollback. Prior foundation and issuance tests run at their respective migration boundaries. Pre-merge and post-merge CI passed; no hosted issuance or payment writes during deployment. No production deployment.

## Remaining gates

CARD-02.4 will prepare hosted lifecycle acceptance with eligible synthetic paid obligations; prior PAY3 archived fixtures cannot be issued cards. Creating test financial records requires explicit opt-in. CARD-03 adds authenticated session-specific token resolution and rejection of old/expired/revoked cards, wrong tenant/class/session and invalid enrolment. ATT-02 later records unique attendance with retained card reference. Automatic activation after full payment (CARD-01), secure downloadable card artifact, permitted email and controlled WhatsApp sharing (CARD-04), zero-fee entitlement policy and device acceptance remain outstanding. Raw token should not be logged or embedded in public URLs; store/download only through controlled artifact handling. No public token lookup. Current changelog unavailable via web; connected database function and RLS docs consulted. SRS/external tracker unchanged.

## Verified development deployment — 2026-12-14

PR #67 merged at ea70dd05d0121efe9589fb63407e4350ad781ee9. Pre-merge SQL/repository CI 49254653969 / 49254653946 and post-merge 49257957292 / 49257957449 succeeded. Exact reviewed blob ff9c66ace87259097a12aa853cd7fdc9453c980d applied as 20261214095011_card_02_lifecycle; filename reconciled unchanged. Three public invoker RPCs allow authenticated execute and deny anonymous execute; no direct client SELECT of private token table. Zero cards, three payments, four allocations, six obligations, LKR 6400 cash and 330 audit events unchanged. Advisor findings unchanged: two private no-policy informational findings, 20 authenticated GraphQL discoverable tables, leaked-password protection disabled. No hosted financial writes or production changes. See [CARD-02.4 HTTP acceptance](card-02-http-tests.md).
