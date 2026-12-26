# MSG-05.1 — Notify.lk SMS transport (provisional)

Baseline develop 2c289317. Phase 1 MSG-01–04 and NFR-01. Owner selected Notify.lk and has an API key. No credentials collected, no live calls, no database migrations, no scheduler change and no deployable Edge entrypoint. This library is intentionally disconnected from the existing simulation worker.

## Contract verification gate
Current Notify.lk provider documentation was unavailable in this session. Candidate POST https://app.notify.lk/api/v1/send, application/x-www-form-urlencoded fields user_id, api_key, sender_id, to (Sri Lankan mobile country code without plus), message. Candidate HTTP 200 JSON status=success means accepted, never delivered. Confirm these details, actual response examples, provider message ID, error/balance codes, idempotency and callback/authentication support from the current Notify.lk dashboard API documentation before connecting a live worker. 480 UTF-16 code units is a provisional conservative application cap, not a provider guarantee; confirm segmentation and cost. No silent truncation. All non-confirmed responses are UNKNOWN, never retried by this adapter. Explicit configuration and injected transport required; no arbitrary endpoint or redirect.

## Secure setup (do not activate yet)
In Notify.lk obtain account User ID and API key and confirm an approved Sender ID, permitted test recipient, balance and cost. Store NOTIFY_LK_USER_ID, NOTIFY_LK_API_KEY and NOTIFY_LK_SENDER_ID only in development Supabase Edge Function secrets when ready; do not place in Flutter, Git, Postman exports or chat. Keep NOTIFY_LK_ENABLED=false until a reviewed live worker, explicit tenant allowlist and test recipient restrictions are deployed. This slice does not read environment variables; the future trusted worker maps them to the config and injects fetch. Never use the simulator for a live tenant. No callback URL exists yet.

## Next slices
- MSG-05.2: durable live dispatch authorization, private worker-only claim/read and outcome RPCs, explicit tenant enablement and simulation/live separation. Recheck consent and source, commit fresh attempt before network, handle ambiguous commit/timeout with no retry and reconcile using provider evidence. Do not grant clients service access. No raw secret/body logs. Define definitive rejection classification only from verified provider documentation.
- MSG-05.3: protected Edge worker, bounded scheduling, sender/budget controls, authenticated callback or status reconciliation if supported. SENT is not DELIVERED. No duplicate resend of accepted/uncertain attempts.
- MSG-05.4: mocked integration and hosted isolated acceptance, owner-approved synthetic recipient only, verify payment/check-in/absence/cancel/reschedule and insufficient balance/failure without business rollback. Reconcile tracker and deployment evidence. Do not send to existing stored student/guardian recipients during tests.

## Verification
Dependency-free node:test mocks cover disabled configuration, invalid recipient/body, form request, no redirects, single invocation, redaction and ambiguous outcomes. No provider requests are performed by tests. CI workflow runs on pull requests to develop/main. Provider documentation, live credentials and hosted end-to-end acceptance remain open.
