# MSG-04.7 — Development Cron activation and hosted acceptance

## Deployment evidence (2026-12-14 UTC)
Owner approved continuation of MSG-04.7. PR #98 merged and CI passed, develop e7e4c7c. Preflight 50/50 exact migration versions, no enabled schedule rows, no events/deliveries, pg_cron available 1.6.4 but not installed. On approved development project tuition-class-management-dev (gbyvposqacszorbagsuy), applied extension-only migration `20261214170647_msg_04_cron_extension.sql`. Supabase now records 51 migrations. This PR reconciles the exact extension SQL; no scheduled job registration in a migration. Official guidance: https://supabase.com/docs/guides/cron/install and https://supabase.com/docs/guides/cron.

Created one development job named `msg-dev-simulation-scheduler` (job id 1, database postgres, owner postgres, active true, schedule `* * * * *`, command `select app_private.run_notification_simulation_scheduler_tick();`). Verified cron.job_run_details run IDs 1 and 2 succeeded at 17:07:00 and 17:08:00 UTC (one row each). No tenant enabled and no external delivery. Job remains active but idle until a synthetic institute is explicitly enabled. Never enable real institutes for simulation: simulated SENT/DELIVERED is not real SMS. Cron schema usage denied to anon/authenticated; no new cron-related advisor finding. Existing app-private default-deny INFO and project GraphQL/password WARNs remain.

## Hosted rollback-only acceptance
Executed the SQL in `supabase/tests/hosted/msg-04-cron-acceptance.sql` on the approved development project under trusted postgres. It creates a synthetic tenant, auth user (no credentials), student, recipient, class, enrolment and cancellation source in a subtransaction. Explicitly calls trusted capture and the same scheduler tick invoked by Cron. Verified queued capture, simulated SENT, scheduler run_count and last_status, immediate NO_DUE cadence, signed DELIVERED callback, exact replay, disable, and full rollback. Result: PASS. Actual cron background runs tested separately on an empty schedule; synthetic work was tested by invoking the exact scheduler function directly in the rollback transaction, not a background worker consuming committed synthetic data. No durable synthetic data or test user left; no triggers disabled; no production data deletion. Post-test counts: institutes 4, audit 411, payments 7, allocations 8, attendance 2, sessions 40; all notification event/delivery/queue/attempt/outcome/resend/simulation/callback/schedule counts 0. One active Cron job, no other jobs. No actual SMS. The existing merged CI covers all five source types; hosted smoke here covers cancellation only, not automatic PAY/ATT/SCH producer hooks. The script is operator-only, not run by generic CI; database/role checks cannot identify a project, so select approved dev explicitly. Do not run on production.

## Development operations
Review project, role, migration parity, existing jobs and schedule rows before registration. Register only if no same-name job exists, with no enabled schedules:
```sql
select cron.schedule('msg-dev-simulation-scheduler','* * * * *','select app_private.run_notification_simulation_scheduler_tick();')
where not exists(select 1 from cron.job where jobname='msg-dev-simulation-scheduler')
and not exists(select 1 from app_private.notification_simulation_schedules where enabled);
```
Monitor job and actual per-institute outcomes separately; a succeeded Cron run means SQL completed, not necessarily successful dispatch. Restrict monitoring to trusted operators:
```sql
select j.jobname,j.active,j.schedule,r.status,r.start_time,r.end_time,r.return_message
from cron.job j join cron.job_run_details r on r.jobid=j.jobid
where j.jobname='msg-dev-simulation-scheduler' order by r.runid desc limit 20;
select institute_id,enabled,run_count,last_run_at,last_status,last_error_sqlstate,next_run_at
from app_private.notification_simulation_schedules;
```
To stop the job use `select cron.unschedule('msg-dev-simulation-scheduler');` and disable any explicitly approved synthetic schedules with `app_private.configure_notification_simulation_schedule`. Do not drop pg_cron or remove existing job history just to pause MSG. Monitor Cron log growth; agree retention before deleting logs. Current worker capacity one item per minute globally; load testing and production capacity pending. Migration is extension-only, intended for Supabase with pg_cron available; shared CI plain Postgres does not install pg_cron or create jobs. No CI modification required for business SQL tests.

## Remaining work
Merge reconciliation after CI. Re-run existing hosted MSG-02.2 notification history and MSG-03.3 manual resend Postman collections. Automatic producer hooks in PAY, ATT, SCH and REP reporting integration remain with respective workstreams; actual provider adapter, credentials/budget, real callbacks and live delivery acceptance deferred. A true committed synthetic cross-session Cron processing test (if needed) requires an approved isolated environment/fixture retention plan; do not bypass immutable evidence to clean up. No tracker update in this change.
