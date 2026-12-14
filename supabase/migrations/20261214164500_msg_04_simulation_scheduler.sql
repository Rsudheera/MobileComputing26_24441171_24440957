-- MSG-04.2: opt-in simulation scheduler state and one bounded polling tick.
-- No cron extension/job, network access, real-provider mode or automatic enablement.
create table app_private.notification_simulation_schedules (
 institute_id uuid primary key references public.institutes(id),
 enabled boolean not null default false,
 interval_seconds integer not null default 60 check(interval_seconds between 60 and 3600),
 next_run_at timestamptz,
 last_run_at timestamptz,
 last_status text check(last_status in ('NO_WORK','BLOCKED','SIMULATED','ERROR')),
 last_error_sqlstate text check(last_error_sqlstate ~ '^[A-Z0-9]{5}$'),
 run_count bigint not null default 0 check(run_count>=0),
 check(enabled=(next_run_at is not null)),
 check((last_status is not distinct from 'ERROR')=(last_error_sqlstate is not null)),
 check((last_run_at is null)=(last_status is null)),
 check((run_count=0)=(last_run_at is null))
);
create index notification_simulation_schedules_due_idx
 on app_private.notification_simulation_schedules(next_run_at,institute_id) where enabled;
alter table app_private.notification_simulation_schedules enable row level security;
revoke all on app_private.notification_simulation_schedules from public,anon,authenticated;

-- Trusted database-only configuration, serialized with worker and business writes.
-- No rows are seeded: an institute has no schedule until explicitly configured.
create function app_private.configure_notification_simulation_schedule(target_institute_id uuid,target_enabled boolean,target_interval_seconds integer)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare s app_private.notification_simulation_schedules%rowtype;
begin
 if target_institute_id is null or target_enabled is null or target_interval_seconds is null
 or target_interval_seconds not between 60 and 3600 then
  raise exception 'Invalid simulation schedule' using errcode='22023',detail='INVALID_NOTIFICATION_SIMULATION_SCHEDULE';
 end if;
 -- Disabling an inactive institute is allowed; enabling is not.
 perform 1 from public.institutes i where i.id=target_institute_id and (not target_enabled or i.status='ACTIVE') for update;
 if not found then raise exception 'Eligible institute required' using errcode='42501'; end if;
 insert into app_private.notification_simulation_schedules as old(institute_id,enabled,interval_seconds,next_run_at)
 values(target_institute_id,target_enabled,target_interval_seconds,case when target_enabled then clock_timestamp() end)
 on conflict(institute_id) do update set enabled=excluded.enabled,interval_seconds=excluded.interval_seconds,
 next_run_at=case when not excluded.enabled then null
  when old.enabled and old.interval_seconds=excluded.interval_seconds then old.next_run_at
  else excluded.next_run_at end
 returning * into s;
 return jsonb_build_object('institute_id',s.institute_id,'enabled',s.enabled,'interval_seconds',s.interval_seconds,
 'next_run_at',s.next_run_at,'run_count',s.run_count,'dispatch_mode','SIMULATION','external_delivery_allowed',false);
end $$;
revoke all on function app_private.configure_notification_simulation_schedule(uuid,boolean,integer) from public,anon,authenticated;

-- Select at most 16 candidates and process at most one institute/item per tick.
-- Acquire institute row before schedule row, matching configuration/worker lock order.
-- Busy institutes are skipped without changing their schedule or retry evidence.
create function app_private.run_notification_simulation_scheduler_tick()
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare candidate_id uuid; s app_private.notification_simulation_schedules%rowtype;
 w jsonb; outcome text; error_state text; busy boolean:=false; finished_at timestamptz;
begin
 for candidate_id in
  select x.institute_id from app_private.notification_simulation_schedules x
  join public.institutes i on i.id=x.institute_id and i.status='ACTIVE'
  where x.enabled and x.next_run_at<=clock_timestamp()
  order by x.next_run_at,x.institute_id limit 16
 loop
  begin
   perform 1 from public.institutes i where i.id=candidate_id and i.status='ACTIVE' for update nowait;
   if not found then continue; end if;
  exception when lock_not_available then busy:=true; continue;
  end;
  select x.* into s from app_private.notification_simulation_schedules x where x.institute_id=candidate_id for update;
  -- Recheck after locking: another tick or config change may have won the race.
  if not found or not s.enabled or s.next_run_at>clock_timestamp() then continue; end if;
  begin
   -- Fixed synthetic acceptance; retry timing/limits and all eligibility checks
   -- remain in existing queue and worker functions. No callbacks fabricated.
   w:=app_private.run_notification_simulation_step(candidate_id,'ACCEPTED');
   outcome:=w->>'status';
   if outcome is null or outcome not in ('NO_WORK','BLOCKED','SIMULATED') then
    raise exception 'Unexpected scheduler worker state' using errcode='55000';
   end if;
  exception when others then
   -- Worker writes in this subtransaction roll back. Keep only SQLSTATE,
   -- never the potentially sensitive database error text or payload.
   error_state:=sqlstate; outcome:='ERROR'; w:=null;
  end;
  finished_at:=clock_timestamp();
  update app_private.notification_simulation_schedules x
   set last_run_at=finished_at,last_status=outcome,last_error_sqlstate=error_state,
    run_count=x.run_count+1,next_run_at=finished_at+make_interval(secs=>s.interval_seconds)
   where x.institute_id=candidate_id returning * into s;
  return jsonb_build_object('status',outcome,'institute_id',candidate_id,'processed',coalesce(w->'processed','false'::jsonb),
   'delivery_id',w->'delivery_id','attempt_id',w->'attempt_id','failure_code',w->'failure_code',
   'error_sqlstate',error_state,'next_run_at',s.next_run_at,'run_count',s.run_count,
   'dispatch_mode','SIMULATION','external_delivery_allowed',false);
 end loop;
 return jsonb_build_object('status',case when busy then 'BUSY' else 'NO_DUE' end,
  'processed',false,'dispatch_mode','SIMULATION','external_delivery_allowed',false);
end $$;
revoke all on function app_private.run_notification_simulation_scheduler_tick() from public,anon,authenticated;
