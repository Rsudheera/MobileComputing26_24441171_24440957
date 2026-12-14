# MSG-03.2 — Durable simulated dispatch fence and bounded retries

Candidate migration 20261214151953_msg_03_dispatch_retries.sql. Requires merged CI-verified MSG-01.2, MSG-02.1, MSG-02.2 and MSG-03.1, all undeployed. Deployment requires explicit owner approval and migration-order coordination. No previous migration edited; no PAY, ATT, SCH or REP changes, no frontend, V2 or actual outbound SMS.

## Internal interfaces

Existing reserve_notification_delivery and release_notification_reservation signatures unchanged. New private app_private.begin_notification_dispatch(target_institute_id uuid,target_reservation_id uuid) requires an exact current unexpired reservation, revalidates recipient, preferences and source under the institute lock, and appends one attempt per reservation. A consumed reservation cannot be released, reused or replayed as usable. STARTED created:true, may_simulate:true, attempt_id, attempt_number, deadline; EXISTING created:false, same attempt, may_simulate:false; stale/unknown or newly BLOCKED has no authorization. No destination/message body or credentials returned. All paths external_delivery_allowed:false. Caller must commit the new attempt before invoking any simulated adapter. No caller may use replay, a rolled-back result or an ambiguous commit response as a fresh submission authorization.

app_private.record_notification_simulation_outcome(target_institute_id uuid,target_attempt_id uuid,target_outcome text) records exactly one trusted simulated outcome. Existing exact outcome replay returns identical evidence with created:false; conflicts raise 22023 NOTIFICATION_OUTCOME_CONFLICT; unknown/foreign returns ATTEMPT_NOT_FOUND. Accept outcome evidence after institute suspension, but new reservations/dispatch require active institute. No client grants, no public write endpoint. Provider result is not supplied by arbitrary user input; only a trusted future simulator can call this boundary. No worker or scheduled execution implemented here.

## Retry semantics

- ACCEPTED: synthetic provider reference SIM- plus uppercase attempt UUID, projected SENT (simulated acceptance only, never actual SMS or DELIVERED). No retry.
- REJECTED_RETRYABLE: definitive non-acceptance; retry after minimum 1 minute for first attempt, 5 minutes for second, and after the existing reservation lease expires. Third rejection exhausts budget. Three attempts maximum per delivery, including initial. Fixed conservative provisional defaults; configurable provider policy follows provider selection.
- REJECTED_FINAL: permanent non-acceptance, FAILED, no automatic retry.
- UNKNOWN: OUTCOME_UNCERTAIN, FAILED, never automatically retry.
- No recorded outcome: attempt remains fenced, QUEUED before two-minute deadline; after deadline history derives FAILED/OUTCOME_UNCERTAIN, still no automatic retry. An authenticated trusted future reconciliation route must establish authoritative provider evidence; currently an unresolved attempt may receive its first definitive simulated outcome late, but an immutable recorded UNKNOWN cannot be overwritten.

No claim of exactly-once external delivery: actual network handoff requires provider-specific idempotency, commit acknowledgement, reconciliation, explicit delivery activation and permission revalidation at final handoff. Never convert a timeout into confirmed non-acceptance. Retry scheduling is eligibility only, not a running worker. Manual resend in MSG-03.3 must reject accepted, ambiguous and unresolved attempts and enforce fresh recipient validation, audit and explicit authorization.

## Storage and status

Private immutable RLS notification_dispatch_attempts and notification_dispatch_outcomes, composite tenant/delivery/reservation FKs, unique reservation and per-delivery attempt number, one outcome per attempt, server timestamps, guard checks and tenant locks. Queue append fence also applies to older reserve/release interfaces. Source events and recipient snapshots remain immutable. Replace only the internal security-invoker status projection using its established columns. Existing authorized history/detail RPCs continue without signature changes; attempt count counts durable simulation dispatch starts, provider ref is null except synthetic acceptance. SENT with SIM- reference is not real provider acceptance; no real delivery status in this stage. Failure projection: PROVIDER_REJECTED_TEMPORARY while scheduled retry, RETRY_LIMIT_REACHED after third, PROVIDER_REJECTED_PERMANENT, OUTCOME_UNCERTAIN, existing pre-dispatch blocks. No automatic send or resend.

## Verification

SQL rollback regression extends exact MSG-02.1 fixture, checks same-reservation replay, foreign scope, in-flight release/claim fence, exact outcome replay and conflict, backoff, two due retries, third exhaustion, expiry of unresolved attempt, unknown fence, immutable evidence, history counts and client grants. Test-only timestamp shifts temporarily disable immutable-update triggers in rolled-back fixture and immediately re-enable; no production time override. Independent-session Python test uses disposable msg03_ci clone of fully migrated cls02_ci inside CI service, verifies actual pg_blocking_pids contention, reservation rollback, independent tenant, one committed dispatch start, identical concurrent outcome, simulated accepted fence, revalidation after reservation, final rejection and cleanup. Baseline empty checked. Static SQL delimiters checked; Python compilation and actual runtime await CI. Local CLI/PostgreSQL unavailable, current web changelog unavailable; connected Supabase documentation consulted. No hosted verification or migrations applied.

No new Postman collection for internal worker interfaces; existing read-only MSG-02.2 collection remains applicable after approved deployment. It cannot exercise private dispatch writes; SQL/CI covers this slice. MSG-03.3 next audited manual resend, then provider simulation adapter, callback protection and activation only with explicit provider/budget approval. Shared capture interface unchanged; PAY/ATT/SCH hooks remain gated on reliable producer integration, safe durable capture/recovery and final dispatch review.

## Verified merge — 2026-12-14

PR #91 merged at 120383da2804ae6ff35cf31e526eb169c90035ed. Pre-merge repository/SQL CI 49321354558 / 49321354520 and post-merge SQL/repository CI 49321677185 / 49321677286 passed. Five MSG migrations pending explicit owner deployment approval (46 repository migrations, 41 hosted). See [audited manual resend](notification-manual-resend.md). No hosted writes or sends.
