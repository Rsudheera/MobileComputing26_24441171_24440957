# ATT-04.3 — Audited attendance corrections

Candidate migration 20261214141000_att_04_attendance_corrections.sql; deployed to development. SRS v1.1 ATT-04 requires an audit reason for corrections; ATT-03 excludes fee-entitlement overrides, and NFR-02 requires retained actor, tenant and timestamp. These requirements are implemented using append-only correction events, not destructive edits.

## Correction policy

Only existing attendance records belonging to a protected finalized held-session roster may be corrected. Both Present to Absent and Absent to Present are supported. Present corrections require a positive obligation covering the session date, exact full settlement by the original closure timestamp, and immutable enrolment membership in the closure manifest. This cutoff and finalized-only correction scope are implementation choices to be confirmed before production. No retroactive payment entitlement, card issuance, grace, fee adjustments, reopening, changed roster membership or automatic SMS. Historical inactive/withdrawn directory records remain eligible for correction through their frozen enrolment. A correction is an administrator's factual attestation, not proof of a scan or continuous presence.

## API contract

POST /rest/v1/rpc/correct_session_attendance with JWT and publishable key:
```json
{"target_institute_id":"<uuid>","target_class_id":"<uuid>","target_session_id":"<uuid>","target_attendance_id":"<uuid>","request_id":"<uuid>","expected_version":0,"corrected_status":"ABSENT","correction_reason":"Incorrect recording"}
```
Both correction writer and history RPC require live ATTENDANCE_RECORD permission, active institute and membership, and the same institute lock. Public invoker wrappers, private definer, empty search_path, no anonymous or direct storage access. Mandatory trimmed reason 5–240 characters, no controls; do not enter sensitive contact/health details or raw tokens. No client-supplied timestamp or recorder.

CORRECTED created:true returns immutable correction event without request_id. EXISTING created:false returns the exact event on matching retry (same actor, target, version, new status and normalized reason), even after a newer event. Do not treat replayed event as current register; refresh. Request-key conflicts raise 22023 CORRECTION_REQUEST_CONFLICT. VERSION_CHANGED returns current_version/current_status and requires fresh user review and request key; NO_CHANGE produces no event. PAYMENT_REQUIRED, ATTENDANCE_NOT_FOUND and SESSION_NOT_FINALIZED are non-writing statuses. Invalid status, reason, version or missing request key raises 22023 INVALID_ATTENDANCE_CORRECTION.

POST /rest/v1/rpc/list_attendance_corrections takes target_institute_id, target_class_id, target_session_id, target_attendance_id, before_version (optional), page_size (1–100, default 50). Returns descending version items, has_more, next_before_version. No raw request key. Authorization is checked independently on every page.

## Storage, audit and frontend

Private attendance_corrections has unique tenant/request and tenant/attendance/version, composite FKs, RLS without direct grants, insert guard checking closure, permission, prior effective status/version, qualifying paid obligation and server timestamp; immutable update/delete/truncate. Audit CORRECT_ATTENDANCE on original attendance ID includes before effective status/version, new event and mandatory reason; correction and audit atomic. Original attendance rows, card references, recording method, timestamps, finalization manifest and original closure summaries remain unchanged.

Register adds original_attendance_status, correction_version (0 if none), latest_correction_id, corrected_at, corrected_by_membership_id. attendance_status and summary counts reflect latest effective status; method, card_id, recorded_at and recorder describe original evidence. A corrected Present may have original FINALIZATION method; display correction metadata rather than claiming a QR scan. Frozen roster count unchanged. Finalization retry/preview continues returning original closure summary; use register for current effective counts. Payment status remains separate, current settlement rather than historical entitlement. Reports must use effective statuses when implemented.

Persist correction intent UUID and exact input before submission; no optimistic success. Retry identical request after network loss, refresh on stale version or replay. Require user confirmation before new correction. No notification delivery; correction-message policy needs separate agreement before messaging is activated.

## Tests and release

Rollback test extends reviewed ATT-04.2 fixture with paid unmarked historical student. Checks both correction directions, same-key retry even after later correction, conflicting key, stale version, no change, invalid reason/status, unknown record, unfinalized session, cross tenant and payment-only staff denial, ungenerated obligation rejection, history pagination, forced exact audit constraint failure, effective register, unchanged original rows/header/audits, immutable corrections and grants. Expected three payment headers/allocations LKR 6000, one closure, four original attendance records, three corrections, twelve audits; all rollback. New migration has seven matched dollar-quoted bodies and test nineteen matched blocks, statically verified. Pre-merge and post-merge CI passed; no local PostgreSQL/CLI runtime, current changelog unavailable (web disabled). No hosted schema or business writes for this candidate. Dedicated independent-session races, late-payment-specific negative regression and hosted acceptance follow ATT-04.4/05. Existing advisor findings from ATT-04.2 remain unchanged until candidate deployment. No production changes or external tracker edits.

## Verified development deployment — 2026-12-14

PR #83 merged at 94579c5b010cb6ff7a7e9ddfea229491f8e02b32. Pre-merge SQL/repository CI 49304865002 / 49304865405 and post-merge 49305219970 / 49305219941 passed. Exact reviewed blob 13079738a663d145991f1965ecf9d35db5ff126c deployed as 20261214141138_att_04_attendance_corrections; filename reconciled unchanged. Zero corrections/finalizations/absences, two original Present, eight retired cards, seven payment headers/eight allocations, LKR 14400 and 411 audits unchanged. Authenticated writer execute enabled, anonymous and direct storage access denied. Security advisor findings: five intentional private RLS-without-policy informational findings (one new), 20 authenticated GraphQL table exposures and leaked-password protection disabled (unchanged). No hosted attendance or financial writes. See [finalization concurrency](session-finalization-concurrency.md).
