# MSG-03.4 / MSG-03.5 — Simulated provider and signed callback protection

SRS MSG-02 distinguishes queued/sent/delivered/failed, MSG-03 requires bounded retries, deduplication and duplicate-callback protection, MSG-04 leaves provider and budget approval pending. This combined PR implements the provider-independent SIMULATION adapter and callback state boundary, not a real provider webhook endpoint or live SMS delivery. No worker scheduler, secrets for external services, network calls, frontend, V2, or other module changes. No migration deployment without fresh explicit owner approval.

## Verified prerequisites and deployment history

PRs #87–92 merged; all pre-merge/post-merge CI passed. Owner approved six migrations; all deployed successfully to development in dependency order. Owner reported both MSG-02.2 and MSG-03.3 Postman collections passed. Independent read-only check: 47 hosted migrations, 0 notification events/deliveries/attempts/manual resends, 411 audits, 7 payments, 2 original attendance records. No raw Postman runner export supplied. The actual hosted versions replace the candidate filenames in Git, using exactly the reviewed blob SHAs (no prior SQL content edits):

| Candidate version | Actual version | Immutable SQL blob |
|---|---|---|
| 20261214144000 | 20261214154105 | e1dd6780d214a1338a3c153ae7d40e7472faacd1 |
| 20261214144631 | 20261214154139 | bb664428206630427defd553b06031b0e8ac343f |
| 20261214145743 | 20261214154149 | 5694458f49baab6f8b276f9cbf3a5510f6d7cc67 |
| 20261214150704 | 20261214154210 | c7d7003cc2d6c9480d420e3ef7343225eadf33f9 |
| 20261214151953 | 20261214154220 | 2beff965e5a1cd076ec87fd9315f780301ac482f |
| 20261214152921 | 20261214154243 | fe9cd0213890be9c4356d247c6ebae2e72546da0 |

Shared CI workflow paths reconciled. Historical docs may refer to original candidate filenames. No SQL migration reapplied or history rewritten. Do not bulk push until this PR merges and exact parity is verified with parallel workstreams.

New candidate 20261214154930_msg_03_simulated_provider_callbacks.sql (48th repository migration, 47 hosted). Deploy only after merge, CI verification, fresh explicit approval and migration-history verification.

## Trusted worker adapter

Reserve through the existing app_private.reserve_notification_delivery interface. Then call app_private.simulate_notification_dispatch(target_institute_id uuid,target_reservation_id uuid,target_scenario text). Uses existing durable begin/outcome APIs, under tenant lock, revalidates source/contact/preference, records simulation attempt, outcome and immutable adapter run in one transaction. No real destination or body leaves the DB. SIMULATED created:true on new work; EXISTING created:false on exact scenario replay; conflict 22023 NOTIFICATION_SIMULATION_CONFLICT; an attempt started by older low-level API cannot be adopted (ATTEMPT_FENCED). Existing stale/blocked results remain intact. Rollback leaves no provider effect. All results external_delivery_allowed:false, no authorization to call a real provider. Test scenario is trusted backend input, never an admin-facing arbitrary value.

| Scenario | Outcome | Effective status |
|---|---|---|
| ACCEPTED | ACCEPTED, SIM- opaque reference | SENT until signed terminal callback |
| TEMPORARY_REJECTION | REJECTED_RETRYABLE | QUEUED with existing bounded retry, or FAILED after exhaustion |
| PERMANENT_REJECTION | REJECTED_FINAL | FAILED |
| INSUFFICIENT_BALANCE | REJECTED_FINAL | FAILED, INSUFFICIENT_BALANCE |
| TIMEOUT | UNKNOWN | FAILED, OUTCOME_UNCERTAIN, fenced |

No fake provider acceptance for timeout. No automatic retry or manual resend of accepted/uncertain attempts, including accepted then delivery failed. This conservative policy requires review when actual provider semantics are known. One manual extra attempt after confirmed non-acceptance remains as previously implemented.

## Signed synthetic callbacks

Private immutable notification_simulator_runs stores per-attempt random 32-byte callback key only for accepted simulation. No direct grants; key never returned. Trusted-only app_private.build_simulated_notification_callback(i,attempt_id,event_id,reported_status) returns institute_id, attempt_id, exact SIM- provider_reference, callback_event_id, reported_status, server event_epoch and HMAC-SHA256 signature. Persist and retry the exact envelope; do not regenerate timestamp for the same event ID. Domain-separated fixed-format synthetic protocol, not real provider verification. No credential is seeded in migration or exposed through admin APIs.

Private app_private.process_simulated_notification_callback(i,attempt_id,provider_reference,event_id,status,event_epoch,signature) validates exact tenant/attempt/accepted run/reference, well-formed signature and constant-length byte comparison, signed timestamp and event identity under institute lock. New event must be within five minutes past/30 seconds future and not predate acceptance (second precision). Verify signature even for replay; exact known event can replay after window without a write, conflicting signed use of event ID raises 22023 NOTIFICATION_CALLBACK_CONFLICT. Invalid input 22023, bad signature/scope/reference 42501, stale timestamp 22023 NOTIFICATION_CALLBACK_EXPIRED. Return immutable receipt metadata only, no signature/key/contact. New callbacks recorded after suspension for historical evidence; no new send allowed. Unique tenant/event key, composite attempt FK, unique APPLIED terminal per attempt and insert guard. Signed SENT is NO_CHANGE before terminal; first DELIVERED/FAILED is APPLIED; subsequent same terminal is NO_CHANGE and conflicting or late SENT is IGNORED_TERMINAL. First valid terminal in commit order wins (provisional synthetic policy; real provider may require different sequence semantics). No callback causes a new attempt or changes payment/attendance/session evidence. Existing effective status view now supports DELIVERED or PROVIDER_DELIVERY_FAILED with callback receipt timestamp, preserves historical attempt and synthetic SIM- reference. Legacy simulated acceptances without an adapter run remain SENT with no callback entry point. No new public webhook or service role REST endpoint.

## Verification

SQL regression in rollback-only fixture exercises all five scenarios, scenario replay/conflict, revoked contact, signed callback source/authentication, stale and future signed timestamps, exact replay and tampered replay, signed event conflict, late and contradictory statuses, two terminal outcomes, no resend after acceptance, private grants and immutable source evidence. Independent Python CI clone exercises actual pg_blocking_pids contention for identical adapter and callback calls, terminal rollback then commit, later conflicting status; clone dropped and baseline empty. Static delimiter checks, runtime SQL and Python compilation pending CI. No local PostgreSQL/CLI; connected docs inspected, web changelog unavailable. No hosted simulator data created, no deployment.

Existing MSG history and resend Postman collections remain applicable after approved deployment. No separate public callback collection: these interfaces intentionally private. Positive populated callback/attempt tests run in isolated CI, not on retained hosted business data. Provider-specific HTTP endpoint, authentication against actual provider specification, secure secret storage/rotation, scheduler and durable dispatch/network reconciliation remain blocked by provider selection and approval.

## Handoff

Capture interface unchanged: app_private.capture_notification_event(institute_id,event_type,source_id). PAY/ATT/SCH own business hooks and committed-source event integration; do not activate live dispatch until producer transaction/outbox contract and provider gate verified. REP should use authorized redacted history/aggregate API, not private storage. MSG-04: approved provider/budget, real adapter, verified webhook, scheduler, credentials and safe release integration; separate approval required. CARD email/WhatsApp not included here. No actual external SMS sends.

## Hosted deployment — 14 December 2026

PR #93 merged at 3dfdbf9; feature CI SQL 49329906137 and repository 49329906143 passed. Owner reported all 43 existing Postman requests passed before this deployment. Owner explicitly approved deployment. Hosted history 47 → 48; actual version 20261214161401, identical reviewed SQL blob de40a696a8f13a3d1e22a31d17086cdb8efd2be7. No migration reapplied. Post-deployment checks: adapter/callback functions present, pgcrypto HMAC executed, simulator tables RLS enabled and no anon/authenticated SELECT, 411 audits, 7 payments, 2 attendance records, 40 sessions unchanged, all notification/simulator evidence counts zero. Repeat read-only Postman smoke after deployment; no live sending or public webhook. MSG-04 remains provider/budget gated.
