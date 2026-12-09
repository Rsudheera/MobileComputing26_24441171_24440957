# Supabase backend

## Cloud-first development (DEC-05, 4 December 2026)

Hosted Supabase is the default backend for Phase 1 development. Local Supabase CLI, Docker startup and CLI linking are optional and deferred due to persistent local Docker storage/container startup failures. This does not change Flutter offline requirements or the application architecture.

| Setting | Value |
| --- | --- |
| Organization | Tution Org |
| Development project | tuition-class-management-dev |
| Project reference | gbyvposqacszorbagsuy |
| Region | Mumbai (ap-south-1) |
| PostgreSQL | 17.12 at verification |
| GraphQL | pg_graphql 1.6.3 at verification |
| Project URL | https://gbyvposqacszorbagsuy.supabase.co |
| GraphQL endpoint | https://gbyvposqacszorbagsuy.supabase.co/graphql/v1 |

[Development dashboard](https://supabase.com/dashboard/project/gbyvposqacszorbagsuy). PostgreSQL connectivity and the GraphQL database engine were verified on 30 November. Anonymous HTTP GraphQL testing was reported successful by the developer on 1 December; authenticated user and RLS tests are still pending. The GraphQL extension migration is already applied remotely as version 20261130172047. Do not apply it again. Security advisor had no warnings on the empty application schema; this does not establish tenant isolation.

## Working with the cloud

1. Access the development dashboard using an authorized account. Use the SQL editor for inspection, GraphQL/Postman for API smoke tests, and the authentication, storage and logs tools as needed.
2. Configure mobile/web clients with the development project URL and publishable key; never distribute a service-role key or database password. Use separate ignored environment settings and synthetic fixtures.
3. Prepare SQL migration changes under supabase/migrations in a task-specific branch and obtain review before applying. Coordinate the shared database change with both developers.
4. Apply reviewed SQL through a migration-aware Supabase management integration or controlled migration runner. Record the actual migration version returned, reconcile it with the Git filename and verify history. If using the dashboard SQL editor for exceptional manual DDL, explicitly reconcile history before further migration work; running SQL alone is not equivalent to recording migration history.
5. Verify database results, RLS with restricted roles and two tenants when relevant, and advisor findings; record evidence in the PR and tracker. Do not edit previously applied migrations.
6. See the [SET-04 environment and release runbook](../docs/environments.md) for environment configuration, secret handling, staging/production isolation and promotion gates. No additional paid resources without approval.

## Optional local setup (deferred)

The retained config.toml targets PostgreSQL 17 and is not runtime-validated. When local Docker is repaired, compare configuration with installed CLI defaults and run supabase start/status; linking the CLI to the development project is optional. Do not push migrations blindly. Local API port 54321, database 54322, Studio 54323. Never commit status output containing credentials.

## Boundaries

SET-03 does not implement application tables, authentication workflows, permissions or RLS policies. Those remain AUTH-02/04/05, INS-02 and subsequent tasks. GraphQL supports authorized reads; protected transactions remain server-side. Keep introspection settings and hosted Auth controls subject to security review. Do not populate live data until security and release gates pass.

See [design documents](../docs/README.md) for the requirements. Notification providers and credentials are deferred.

## Authentication setup (AUTH-02)

Follow the [hosted authentication baseline](../docs/authentication.md) and [Postman smoke tests](tests/postman/auth-02.postman_collection.json). Hosted dashboard settings and synthetic HTTP tests require manual verification; no tenant permissions are granted by login alone.

## Session lifecycle and recovery (AUTH-03)

See [session and recovery runbook](../docs/session-recovery.md) and [session smoke tests](tests/postman/auth-03-session.postman_collection.json). Use a dedicated confirmed test identity; manual email recovery and client integration remain separate.

## Authorization foundation (AUTH-04)

Review [authorization contract](../docs/authorization.md), [SQL candidate](drafts/auth-04-authorization.sql) and [rollback-only SQL assertions](tests/auth-04-foundation.sql). Draft SQL is not a deployed migration; apply only through the reviewed migration-aware workflow and reconcile the assigned version. No direct client table access until AUTH-05.
