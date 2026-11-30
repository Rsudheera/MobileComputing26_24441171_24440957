# Supabase backend

SET-03 establishes the local configuration and cloud project setup procedure. SET-04 handles development/staging conventions. Database schema, authentication workflows, RLS and application logic are separate implementation tasks.

## Local setup

Prerequisites: Git, Docker running, and Supabase CLI installed using a supported installation method. Record the tested CLI and PostgreSQL versions before the team pins them. From the repository root:

```sh
supabase --version
supabase start
supabase status
```

The checked-in config is a minimal local baseline, not yet validated by running the CLI. Compare against the CLI-generated defaults for the installed release and align PostgreSQL major version with the cloud project before migrations.

Local API: http://127.0.0.1:54321
Local PostgreSQL: port 54322
Local Studio: http://127.0.0.1:54323

Use synthetic data only. The seed file is currently a placeholder. Do not commit output from supabase status (it may contain credentials). Use supabase stop to stop the local stack.

## Cloud development project

1. Create a development project in the team's Supabase organization. Choose an appropriate nearby region available on the selected plan, and a strong database password stored in a password manager. Do not create production resources yet.
2. Review billing and limits before provisioning. Record only the non-secret project reference, region and PostgreSQL major version.
3. Enable/verify GraphQL support and verify the authenticated GraphQL endpoint with a non-privileged test context. GraphQL is for authorized reads; trusted transactional mutations remain server-side.
4. Use the CLI's interactive authentication (never commit an access token). From repository root:
   ```sh
   supabase login
   supabase link --project-ref YOUR_DEV_PROJECT_REF
   ```
5. Verify the linked reference targets development, not production. Inspect migration history before applying any migrations. There are no application migrations in SET-03.
6. Store cloud secrets in the appropriate secret manager. Only public client URL/publishable key may be distributed to authorized clients; RLS must protect all exposed application data before use.
7. Confirm local startup and cloud connectivity, and record non-secret evidence in the PR.

## Boundaries

Do not expose service-role keys to Flutter or web. The local auth signup switch is a development setting, not approval for unrestricted production signup. Institute onboarding, verification, roles and RLS are designed in DOC-05/06 and implemented in AUTH-02/04/05 and INS-02. No public business tables are created by this task. Do not deploy or populate live data until security tests pass.

See [design documents](../docs/README.md) for the authoritative project requirements. Notification providers and their credentials are deferred. Local settings do not automatically configure hosted Supabase projects.
