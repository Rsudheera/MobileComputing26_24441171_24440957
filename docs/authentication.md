# AUTH-02 — Hosted authentication baseline

Status: proposed for review; dashboard configuration and HTTP tests pending. Target: development only, project gbyvposqacszorbagsuy. No application tables or users were created by the initial assessment (0 Auth users, 0 public application tables, no security advisor warnings on empty schema).

## Requirements and boundaries

Tracker AUTH-02 implements identity authentication; SRS AUTH-01 covers sign-in, reset, session expiry and deactivation. SRS AUTH-02/03 cover authorization and invitations, implemented by tracker AUTH-04/05 and later onboarding. INS-01 requires verified registration contact and terms acceptance before first owner activation. Teachers/students are records, guardians recipients only. A verified Auth identity is not an institute membership. Never derive privileges from user_metadata or from a client-selected institute ID. Do not create an administrator role via public signup. No business data access until live membership checks, RLS and explicit grants are implemented and tested.

## Proposed development dashboard configuration (record actual settings)

1. Open the development project, Authentication > Providers/Sign In. Enable Email; require Confirm email. Keep anonymous sign-ins, phone and unused external providers disabled. Temporarily disable public user signup for controlled identity-only smoke tests; future owner self-registration requires an explicit onboarding flow under INS-01/02. Do not ship with signup disabled if onboarding depends on it.
2. Minimum password length 12 characters (proposed project baseline, not an SRS numerical requirement); allow passphrases and use unique generated test passwords. Enable leaked-password protection if available without new cost; preserve rate limits and secure email change/password change options where supported. Never disable verification just to make tests pass.
3. URL Configuration: confirm existing Site URL; for local web development use http://localhost:3000 only if it is the actual dev web origin. No wildcards, placeholder production domains or unregistered mobile schemes. Add exact callback paths only when clients implement them; AUTH-03/SET-02 coordinate callback and deep-link configuration. Email confirmation may succeed even if redirect destination is not running; end-to-end redirect remains untested until client exists.
4. Use project/team-controlled mailboxes. Built-in SMTP is restricted to authorized team addresses and limited throughput; custom SMTP is needed for broader onboarding. Do not configure a paid service without approval. Actual email delivery and verification must be tested before enabling public onboarding.
5. Authentication > Users: use Add user/Create user for one or two synthetic test identities (team-controlled address and unique password stored privately); auto-confirm only for a clearly labelled credential smoke-test identity, not as evidence of verification. To test verification itself, use a separate unconfirmed identity and actual confirmation workflow when supported. Dashboard-created identities have no institute permissions. Never insert directly into auth.users or manipulate password hashes. Remove only known test identities after tests if appropriate; do not delete existing users.
6. Record non-secret settings and evidence in PR; no changes to production, no privileged keys in client code.

## API smoke tests

Import supabase/tests/postman/auth-02.postman_collection.json in Postman. Set private/local values for publishableKey, testEmail and testPassword in an unsynced environment, not in the shared collection. Clear tokens afterwards; never export or share credentials or token-bearing screenshots. Login POST /auth/v1/token?grant_type=password (apikey publishable key, JSON email/password). GET /auth/v1/user with Authorization Bearer user JWT validates identity. POST /graphql/v1 with apikey and same user JWT queries { __typename }; verify data.__typename = Query and no errors. Negative login must not return a session; tampered JWT must be rejected at user endpoint. The GraphQL smoke test proves connectivity, not tenant isolation. No HTTP requests have been executed by ChatGPT; capture status and pass/fail only. Email verification: demonstrate unconfirmed login rejected, confirm through email, then login succeeds; auto-confirmed dashboard test does not count. Session expiry, refresh rotation, reset, deactivation and logout semantics under AUTH-03. Authorization/RLS under AUTH-04/05, institute creation and staff invitations under onboarding/permission tasks. Test records only.

## Client integration

Use SET-04 public URL and publishable key. Flutter uses supabase_flutter and signInWithPassword(email: ..., password: ...); web uses supabase-js signInWithPassword({email,password}); use SDK-managed sessions and secure storage, never manually persist passwords. Web SSR uses the supported PKCE/cookie approach when framework chosen. Only show operational screens after server-confirmed active institute membership; until that backend exists, show a no-access state. Do not log tokens, emails or password values. Generic invalid-credentials errors in UI, distinguish network failures without disclosing account existence. Avoid automatic retry storms. Do not send publishable key as bearer token. Use current user JWT for protected API requests; refresh via SDK.

## Acceptance and evidence

- Actual hosted settings reviewed and documented; synthetic login success and invalid credentials rejection; GET user and JWT GraphQL positive tests; invalid JWT rejection.
- Actual email confirmation path tested or explicitly outstanding, including SMTP limits and callback implementation.
- No tenant authorization claimed; no live student data or additional cloud resources.
- PR reviewed, CI passed, and sanitized test evidence recorded before tracker Done.

References: https://supabase.com/docs/guides/auth/passwords ; https://supabase.com/docs/guides/auth/password-security ; https://supabase.com/docs/guides/auth/redirect-urls ; https://supabase.com/docs/guides/auth/auth-smtp ; https://supabase.com/docs/guides/graphql/api .
