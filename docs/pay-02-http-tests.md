# PAY-02.5 — Development fee management HTTP acceptance

Collection: [pay-02-fee-management.postman_collection.json](../supabase/tests/postman/pay-02-fee-management.postman_collection.json). The reviewed fee policy, obligation, generation and outstanding query migrations are deployed in the development project. This collection contains 64 ordered requests. No service-role credentials, test passwords, access tokens or real student identities are committed.

## Required environment

Reuse the dedicated synthetic test environment from ENR-02.2. Set the following locally (never commit or share secrets):

| Variable | Value |
| --- | --- |
| baseUrl | https://gbyvposqacszorbagsuy.supabase.co |
| publishableKey | Development publishable API key |
| ownerAEmail, ownerAPassword | Existing synthetic institute A owner login |
| ownerBEmail, ownerBPassword | Existing synthetic institute B owner login |
| staffEmail, staffPassword | Existing synthetic institute A ADMIN_STAFF login |
| ownerAInstituteId, ownerBInstituteId | Existing distinct synthetic institute UUIDs |
| allowFixtureCreation | YES |
| payDeploymentConfirmed | YES |
| payImmutableFixturesAccepted | YES |

The collection checks exact development URL, environment values, distinct accounts, active memberships, synthetic institute names and Asia/Colombo timezone before creating data. It reads the existing staff PAYMENT_RECORD permission without changing it, and tests either permitted or restricted read behavior accordingly. All mutations are limited to newly created synthetic fixtures. No institute default is changed. Use Postman Collection Runner with one iteration, full ordered collection, and no parallel requests. Run before the final two local calendar days of a month (at least two future dates must remain); do not cross institute-local midnight. Do not run on production.

## What it verifies

- Authenticated owners and staff, isolated tenants, owner-only policy mutation and generation.
- Inherited current policy, future class-specific policy (50% threshold, 75% rate), duplicate and invalid policy rejection, restoration of inheritance and retained history.
- Exact 50% and full coverage, future custom-rate preview and no-coverage result.
- Explicit calendar confirmation, changed preview rejection, current-month generation only, two immutable obligations and replay without duplication.
- Summary totals, tied-date cursor pagination, student filtering, upcoming fees, empty balance, invalid limits, staff permission behavior, foreign and anonymous denial.
- Cancellation, withdrawal and archival of newly created fixtures; historical obligations remain readable and unchanged.

Current-month preview expectations are derived from the institute's applicable policy rather than assuming the test institute uses system defaults. Due-today/overdue/zero-fee and additional negative cases are covered in the isolated SQL regressions; this HTTP collection does not manipulate the database clock or institute-wide policies to manufacture them.

## Permanent test data warning

The successful run leaves two immutable synthetic fee obligations and their audit history in the development database. They cannot be deleted or modified using the application. They will remain visible in generated-fee reports when the synthetic records are included. Successful cleanup cancels the four synthetic sessions, withdraws the three synthetic enrolments and archives the one synthetic class and three synthetic students; it does not delete the obligations or policy versions. On failure the runner stops and some fixtures may remain; inspect the unique PAY-prefixed class and student codes and the runner results before rerunning. A new full run generates a different unique fixture prefix and may create two more permanent obligations. Do not manually delete immutable rows.

## Acceptance

Import collection, select the development environment, set the explicit opt-ins, and run once. Record the request/test counts, failures if any, date, and synthetic fixture prefix/obligation IDs from the results. All assertions must pass before closing PAY-02.5. Script syntax and JSON structure checked during authoring; hosted JWT HTTP execution passed according to the developer report dated 2026-12-14. SQL CI uses rollback-only synthetic records and does not execute this hosted collection. No additional schema changes in this PR beyond reconciling the deployed query migration filename. PAY-02.6 final verification and PAY-02.7 frontend handoff follow acceptance.

## Acceptance record — 2026-12-14

Developer reported all Postman tests passed for the 64-request collection merged in PR #49 (9adf09e1157bf4b12bcabaa0a0d272117bbb3d18). Exact assertion count and exported Runner report were not supplied; record the pass as user-reported, not an independently replayed HTTP run. Both post-merge CI workflows succeeded (49215218668 and 49215218688). Independent read-only database verification found two retained synthetic obligations for a single PAY-prefixed archived class, both students archived, amounts LKR 1200.00 (1 of 2 days, 60%) and LKR 2000.00 (2 of 2 days, 100%), system default policy, one generation audit per obligation, total LKR 3200.00. No duplicate obligations or non-test obligations observed in the count. All 21 migration filenames match the development migration history. See [PAY-02 closure and handoff](fee-management-frontend-handoff.md). Do not rerun merely to obtain counts; that would create additional immutable fixtures.
