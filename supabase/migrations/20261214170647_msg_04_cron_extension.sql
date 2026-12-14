-- MSG-04.7: install Supabase Cron infrastructure only; no jobs or enabled schedules.
create extension if not exists pg_cron with schema pg_catalog;
grant usage on schema cron to postgres;
grant all privileges on all tables in schema cron to postgres;
