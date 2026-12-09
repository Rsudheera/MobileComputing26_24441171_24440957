# Environment and release runbook — SET-04

Status: proposed for PR review. Cloud-first per DEC-05; no local Docker requirement.

| Environment | Project | Branch / release source | Status |
| --- | --- | --- | --- |
| development | tuition-class-management-dev (gbyvposqacszorbagsuy) | reviewed feature PRs into develop | active, Mumbai ap-south-1, PostgreSQL 17 |
| staging | tuition-class-management-staging | approved release candidate from develop | planned; no project reference yet |
| production | tuition-class-management-prod | approved main release/tag | planned; no project reference yet |

Keep projects, users, buckets, provider credentials, signing keys, redirect allowlists and data separate. Do not provision new resources until both developers approve plan, budget and region. Until staging exists, use coordinated synthetic-data tests in development only; destructive tests and release qualification require an isolated approved environment. Never copy production student/guardian records to dev.

## Client configuration

Use the root .env.development.example, .env.staging.example and .env.production.example as a common contract. APP_ENV, SUPABASE_URL and SUPABASE_PUBLISHABLE_KEY are public client settings. Copy the selected example to an ignored local file, or inject values using build tooling. No automatic fallback to development for a release. SET-02/DEP-02 implement app-specific configuration loaders and build checks; no application loader is implemented here. Flutter can map these public values to Dart defines; web may map to its framework public env variables. Validate the target project against the approved environment mapping before builds; staging/production fail closed until provisioned and mapped. Do not put privileged credentials in Flutter defines or browser variables. Auth access tokens are obtained at runtime, not build time.

## Secrets and GitHub settings

Repository Settings > Environments: create development, staging and production as supported by the repository plan. Record environment-scoped SUPABASE_PROJECT_REF and SUPABASE_URL as variables; no staging/production values until provisioned. Protect staging/production deployments with approved release refs and required reviewer gates where supported. Development deployments use reviewed develop commits. If plan does not support protection, maintain explicit two-person approval and do not enable automated production deployment. Verify Ruwan's access and branch protection separately (SET-01).

Supabase dashboard API Keys: use the publishable key for public clients. Store function/provider secrets in the target project's Edge Function secret management, separately per environment. Prefer platform-provided runtime credentials; use privileged access only within trusted server code with explicit authorization. A future CI runner uses a narrowly scoped deployment identity/access token in environment secrets (SUPABASE_ACCESS_TOKEN, and SUPABASE_DB_PASSWORD only if the selected runner requires it). Do not create unnecessary credentials now. Do not share privileged keys in chat, PRs, logs or templates. Rotate exposed credentials, revoke obsolete access and document ownership. GitHub settings and secret creation must be verified manually; this PR does not configure repository settings or create secrets.

## Migration promotion

Git is the reviewed source of SQL; deployed migration history must match Git. Current development baseline: 20261130172047_enable_pg_graphql.sql, already applied. No reapplication.

1. Coordinate a change with both developers; draft a new versioned migration and tests in a task PR. Use a deterministic version and migration-aware tooling; do not edit already applied SQL.
2. Review SQL, explicit grants and RLS, transaction boundaries, locks, data preservation, backward compatibility, and recovery plan. Record exact commit and target ref; do not deploy an unreviewed change.
3. Verify target ref and current migration history. Apply approved SQL with migration-aware management integration/runner. If the management tool assigns a version, reconcile the filename and history through reviewed Git changes before promotion. Do not use ad hoc SQL editor DDL as normal deployment path.
4. Verify history, expected schema, smoke queries, restricted-role tests and advisors. Record results; stop on failure or drift.
5. Once staging exists, apply the same immutable migration sequence from the release candidate using a runner that preserves versions across environments. If the available runner cannot preserve versions, stop and resolve before promotion. Run integration, RLS, offline, payment and notification tests as applicable. Both developers approve release evidence.
6. Production requires separate project, approved main release/tag, backup/restore readiness and explicit authorization. Promote only verified versions and compatible functions/builds. No automatic deployment on PR or merge under SET-04; automated deployment belongs to DEP-01.

## Failure and recovery

Stop promotion if history differs, wrong target, unexpected permission, failing smoke checks or data loss risk. Record migration version, commit, target and sanitized error. Do not blindly rerun or repair history. Prefer reviewed forward fixes for applied changes; rollback application/functions to compatible artifacts where safe. For destructive or irreversible changes, require tested backup/restore and explicit recovery plan before execution. Restore only after approval, assessing data loss since backup; verify restored schema, permissions, business records and client compatibility. No production recovery drill performed yet.

## Verification checklist

- Development project/ref, region, PostgreSQL and existing migration baseline confirmed.
- Templates contain placeholders only for keys and unprovisioned URLs; no privileged values in client files.
- CI validates config template names/content and existing baseline migration; no deployment or secrets required.
- Repository environment settings, branch rules, access and manual approvals verified by team before enabling deployments.
- Staging/production provisioning and end-to-end deployment, recovery and release tests deferred until approved under SET-04/DEP-01/release gates.
- RLS, authentication and business logic tests remain implementation tasks; baseline smoke check is not a security certification.
