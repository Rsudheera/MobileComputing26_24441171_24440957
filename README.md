# Tuition Class Management System

Private monorepo for the multi-tenant tuition institute administration system. Phase 1 targets institute administrators and authorised staff, not teacher/student login.

## Structure

- `apps/mobile/` — Flutter mobile client (partial offline attendance and cached payment checking, pending approval of offline scope).
- `apps/admin-web/` — online admin portal; framework to be selected.
- `supabase/migrations/` — versioned PostgreSQL schema and RLS policies.
- `supabase/functions/` — trusted backend operations and notification integration.
- `supabase/tests/` — database, authorization and isolation tests.
- `docs/` — technical design references.
- `scripts/` — development automation.
- `.github/` — pull request templates and CI.

## Getting started

Clone this repository and check out `develop`. Follow [CONTRIBUTING.md](CONTRIBUTING.md). Application scaffolding and environment setup are separate SET-02 and SET-04 tasks. SET-03 uses the shared hosted Supabase development project; local Supabase CLI and Docker are optional and deferred (DEC-05, 4 December 2026). See [backend setup](supabase/README.md). This repository does not yet build or deploy a complete application.

See [SET-04 environment and release runbook](docs/environments.md). Copy the appropriate named example configuration when the relevant application is initialized. Never commit real credentials, student records or private production data.

## Design baseline

See [docs/README.md](docs/README.md) for project documents. PostgreSQL remains authoritative for payment and attendance confirmation; RLS and trusted server transactions enforce tenant isolation. Offline attendance is pending until accepted by the server.
