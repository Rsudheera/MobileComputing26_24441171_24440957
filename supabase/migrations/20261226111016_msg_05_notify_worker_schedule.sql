-- MSG-05.3c: opt-in, bounded live-test tick. No scheduled job or secrets seeded.
create table app_private.notification_live_test_schedules (
 institute_id uuid primary key references app_private.notification_live_test_config(institute_id) on delete restrict,
 enabled boolean not null default false,
 interval_seconds integer not null check(interval_seconds between 60 and 3600),
 next_run_at timestamptz,
 last_tick_at timestamptz,
 check(enabled=(next_run_at is not null)),
 check(next_run_at is null or isfinite(next_run_at)),
 check(last_tick_at is null or isfinite(last_tick_at))
);
alter table app_private.notification_live_test_schedules enable row level security;
revoke all on app_private.notification_live_test_schedules from public,anon,authenticated,notify_lk_worker;

-- Trusted operator only. Disable can be used after institute/config suspension.
create function app_private.configure_notify_lk_schedule(i uuid,target_enabled boolean,target_interval_seconds integer)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
begin
 if i is null or target_enabled is null or target_interval_seconds is null or target_interval_seconds not between 60 and 3600 then
 raise exception 'Invalid live test schedule' using errcode='22023'; end if;
 perform 1 from public.institutes x where x.id=i and (not target_enabled or x.status='ACTIVE') for update;
 if not found or not exists(select 1 from app_private.notification_live_test_config c where c.institute_id=i and (not target_enabled or c.disabled_at is null)) then
 raise exception 'Eligible live test configuration required' using errcode='42501'; end if;
 insert into app_private.notification_live_test_schedules as s(institute_id,enabled,interval_seconds,next_run_at)
 values(i,target_enabled,target_interval_seconds,case when target_enabled then clock_timestamp() end)
 on conflict(institute_id) do update set enabled=excluded.enabled,interval_seconds=excluded.interval_seconds,
 next_run_at=case when not excluded.enabled then null when s.enabled then greatest(s.next_run_at,excluded.next_run_at) else excluded.next_run_at end;
 return jsonb_build_object('status',case when target_enabled then 'SCHEDULE_CONFIGURED' else 'SCHEDULE_DISABLED' end,'interval_seconds',target_interval_seconds);
end $$;

-- Dedicated machine role only. Same committed claim and exact destination fence
-- as the manual path. No payload on non-started responses. One per due tick.
create function app_private.notify_lk_worker_tick(i uuid,approved_destination text)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare s app_private.notification_live_test_schedules%rowtype; did uuid; t timestamptz;
begin
 if session_user<>'notify_lk_worker' then raise exception 'Worker login required' using errcode='42501'; end if;
 if i is null or approved_destination is null or approved_destination !~ '^\+947[0-9]{8}$' then raise exception 'Invalid worker scope' using errcode='22023'; end if;
 begin
 perform 1 from public.institutes x where x.id=i and x.status='ACTIVE' for update nowait;
 if not found then return jsonb_build_object('status','NOT_AUTHORIZED','may_send',false); end if;
 exception when lock_not_available then return jsonb_build_object('status','BUSY','may_send',false); end;
 if not exists(select 1 from app_private.notification_live_test_config c where c.institute_id=i and c.disabled_at is null and c.destination=approved_destination and c.sender_id='NotifyDEMO') then
 return jsonb_build_object('status','NOT_AUTHORIZED','may_send',false); end if;
 select x.* into s from app_private.notification_live_test_schedules x where x.institute_id=i for update;
 t:=clock_timestamp();
 if not found or not s.enabled or s.next_run_at>t then return jsonb_build_object('status','NOT_DUE','may_send',false); end if;
 -- Rate-limit even when no work. No overlap with unresolved or ambiguous prior
 -- submissions: halt future automatic claims until explicit operator review.
 update app_private.notification_live_test_schedules x set last_tick_at=t,next_run_at=t+make_interval(secs=>s.interval_seconds) where x.institute_id=i;
 if exists(select 1 from app_private.notification_dispatch_attempts a left join app_private.notification_live_outcomes o on o.institute_id=a.institute_id and o.attempt_id=a.id
 where a.institute_id=i and a.dispatch_mode='NOTIFY_LK' and (o.attempt_id is null or o.outcome='UNKNOWN')) then
 return jsonb_build_object('status','REVIEW_REQUIRED','may_send',false); end if;
 if (select count(*) from app_private.notification_dispatch_attempts a where a.institute_id=i and a.dispatch_mode='NOTIFY_LK') >=
 (select c.max_attempts from app_private.notification_live_test_config c where c.institute_id=i) then
 return jsonb_build_object('status','BUDGET_EXHAUSTED','may_send',false); end if;
 select d.id into did from app_private.notification_deliveries d
 join app_private.notification_events e on e.institute_id=d.institute_id and e.id=d.event_id
 join app_private.notification_live_test_config c on c.institute_id=d.institute_id
 left join lateral (select q.action,q.lease_until from app_private.notification_queue_events q where q.institute_id=i and q.delivery_id=d.id order by q.version desc limit 1) q on true
 where d.institute_id=i and d.destination=approved_destination and d.initial_status='QUEUED'
 and d.captured_at>=c.enabled_at and e.occurred_at>=c.enabled_at
 and (q.action is null or q.action='RELEASED' or (q.action='RESERVED' and q.lease_until<=clock_timestamp()))
 and app_private.notify_lk_test_eligible(i,d.id)
 order by d.captured_at,d.id limit 1;
 if did is null then return jsonb_build_object('status','NO_WORK','may_send',false); end if;
 return app_private.notify_lk_worker_claim(i,did,approved_destination);
end $$;
revoke all on function app_private.configure_notify_lk_schedule(uuid,boolean,integer),app_private.notify_lk_worker_tick(uuid,text) from public,anon,authenticated,notify_lk_worker;
do $$
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
 execute 'revoke all on app_private.notification_live_test_schedules from service_role';
 execute 'revoke all on function app_private.configure_notify_lk_schedule(uuid,boolean,integer),app_private.notify_lk_worker_tick(uuid,text) from service_role';
 end if;
end $$;
grant execute on function app_private.notify_lk_worker_tick(uuid,text) to notify_lk_worker;
