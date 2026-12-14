# ATT-02.2 — Atomic QR attendance recording

Candidate migration 20261214111500_att_02_card_attendance_api.sql; deployed to development. SRS v1.1 ATT-01/02/06 requires authorized selected-session check-in, one Present per student/session, timestamp, method and administrator identity, and Already marked for repeated scans. ATT-05/AC-05 additionally require deduplicated optional notification; that integration is not yet implemented.

## API

POST /rest/v1/rpc/record_card_attendance with the signed-in user JWT and publishable key.

```json
{"target_institute_id":"<uuid>","target_class_id":"<uuid>","target_session_id":"<uuid>","qr_token":"<exact 64 lowercase hex characters>","recording_method":"QR_SCAN"}
```

recording_method QR_SCAN or TOKEN_INPUT; token input is not a roster-based override. The public invoker wrapper invokes the private definer with empty search_path. Authenticated execute only, anonymous denied. lock_people_actor enforces ATTENDANCE_RECORD and live session/user both before and after institute/membership locks. Re-evaluates the exact token via the private evaluator inside the write transaction, never trusts a VALID preview or supplied student/card/recorder/timestamp. Positive full settlement, paid coverage, enrolment, active student/class, lifecycle and session checks remain unchanged.

A currently eligible token resolves the student/session key. If attendance exists, return the immutable original record and ALREADY_MARKED (created:false); another method, staff member or valid replacement token cannot overwrite it. Old/revoked tokens still reject before lookup; no lookup by invalid token. For a new check-in, require SCHEDULED, not finalised, institute-local session_date equal to server clock local date and clock before ends_at. **Provisional development rule:** permits arrival before scheduled start on the same calendar day (including earlier that day), forbids recording on earlier days, after scheduled end or after completion. No late threshold; exact early/late cutoff and exception handling require owner agreement before real rollout. Existing eligible duplicate may return ALREADY_MARKED outside the new-write time window, while preview eligibility still passes. Finalised or invalid card/session rejects. Use future ATT-03 register/history for authorized reconciliation when card no longer validates.

Record Present and one RECORD_CARD_ATTENDANCE audit in same transaction. Insert trigger rechecks constraints and stamps server time; writer verifies stamped time did not cross boundary. Audit failure rolls back attendance. Unique (institute_id,session_id,student_id) and institute serialization prevent duplicate records; independent concurrent connections will be exercised in ATT-02.3. Audit contains safe row fields only, not raw token/digest.

| Outcome | Meaning |
|---|---|
| RECORDED | valid:true, recorded:true, created:true, attendance row returned |
| ALREADY_MARKED | valid:true, recorded:true, created:false, exact original attendance row |
| CHECK_IN_NOT_OPEN | New write outside provisional time/status policy |
| Other CARD-03 business status | invalid current eligibility; no write or historical attendance disclosed |
| 42501 | unauthorized/expired session or permission |
| 22023 INVALID_ATTENDANCE_METHOD | unsupported method |
| 22023 CHECK_IN_NOT_OPEN | server clock crossed boundary during insert, rollback |

Normal business rejection returns status, valid:false, binding:false, recorded:false, created:false, attendance:null. Success adds student_code/student_name from current directory and safe attendance fields id, institute_id, class_id, session_id, student_id, enrolment_id, obligation_id, card_id, status, method, recorded_by_membership_id, recorded_at. recorded:false means request did not confirm attendance, not that no historical record exists. No raw token, digest, contacts or financial amounts. Use server acknowledgment only; no optimistic or offline Present, no repeated SMS. Transport loss is unknown; retry same token/context while eligible, use future register read if no longer valid. Do not cache a preview as authority.

## Tests and remaining gates

Rollback SQL tests construct current-day coverage and future synthetic session, use actual cash/card RPCs, assert future rejection, malformed/unknown and invalid session/permission handling, attendance-only staff success, owner cross-method duplicate, replacement and revoked token behavior, audit failure rollback and successful retry, server timestamp, original attendance and exact audit/ledger counts. Fixture totals two records, two payment headers, three allocations LKR 5200, four card versions, two attendance audits and nine overall audit events. All rollback; pre-merge and post-merge CI passed. No live HTTP or concurrent attendance write test yet; no hosted attendance or financial writes by assistant. Current changelog inaccessible (web disabled); connected database/RLS docs and deployed schema inspected; CLI unavailable, candidate file follows established reviewed-migration workflow.

Next ATT-02.3 independent SQL connection duplicate, rollback, permission and card state races, check-in boundary cases; ATT-02.4 hosted collection with explicit synthetic fixture consent and frontend handoff. ATT-03 register/manual attendance, ATT-04 finalisation/absence/corrections, ATT-05 notification outbox and deduplication remain separate. Full AC-05 still pending notification event support. No provider calls or SMS, no actual device acceptance or offline scanning, no production rollout. SRS/external tracker unchanged.

## Verified development deployment — 2026-12-14

PR #73 merged at 46b3b7e5067c91bb4a0f3f93fce5cbbb735ebcc2. Pre-merge SQL/repository CI 49272487316 / 49272487195 and post-merge 49282352495 / 49282352480 passed. Exact reviewed blob aa00d7d4a1f390ee5032cfc7c2e22d6739381a0e applied as 20261214121706_att_02_card_attendance_api; filename reconciled unchanged. Public invoker RPC authenticated execute true, anonymous false; direct attendance table access denied. Zero attendance rows, five retired cards, five payment headers, six allocations, nine obligations, LKR 10400 and 377 audits unchanged. Advisor findings unchanged: three intentional private RLS-without-policy informational findings, 20 authenticated GraphQL discoverable tables, leaked-password protection disabled. No hosted check-ins, production changes or extra financial records. See [attendance concurrency](attendance-concurrency.md).
