# Development workflow

Ruwan: mobile and admin web. Ashen: Supabase, database and backend. Both review shared changes.

## Branches

- main: stable release branch.
- develop: integration branch.
- feature/<TASK-ID>-<short-name>: branch from develop.
- fix/<TASK-ID>-<short-name>: bug fix from develop.
- hotfix/<TASK-ID>-<short-name>: urgent fix from main; merge back into develop.

```sh
git switch develop
git pull --ff-only origin develop
git switch -c feature/SET-02-flutter-setup
# make changes and run relevant checks
git add <changed-files>
git commit -m "chore(SET-02): initialize Flutter app"
git push -u origin feature/SET-02-flutter-setup
```

Open a PR targeting develop. Include tracker task ID, scope, testing evidence and migration/security implications. Obtain one approval from the other developer; resolve comments, pass available checks, and squash merge feature PRs. Delete merged feature branches. Release PRs target main after testing; use a release merge that preserves develop ancestry. Tag releases after approval. No direct pushes, force pushes or deletion on main/develop (bootstrap exception only); enforce via branch rules when plan/settings permit. Never bypass review just because rules cannot be enabled.

## Commits

Use Conventional Commits: feat, fix, docs, chore, refactor, test, ci, perf; scope is the task ID. Example: `feat(AUTH-02): configure authentication`.

## Security and quality

Never commit credentials, .env files, service-role keys, signing keys, real student data or production dumps. Use least-privilege credentials and synthetic fixtures. Do not modify applied migrations; add a new migration. Test RLS using at least two institutes and restricted staff. Keep protected operations server-authoritative. Record tracker progress and link PRs; completion requires review and applicable tests.
