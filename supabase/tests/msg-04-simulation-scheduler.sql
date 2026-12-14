-- MSG-04.2 regression. Run only appended to isolated MSG-02.1 fixture.
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; ib uuid:=current_setting('attclose.ib')::uuid;
 p jsonb; q jsonb; did uuid; before_count bigint; due timestamptz;
begin
 if current_database()<>'cls02_ci' or (select count(*) from app_private.notification_events)<>9 then raise exception 'Scheduler CI fixture missing'; end if;
 if exists(select 1 from app_private.notification_simulation_schedules) then raise exception 'Scheduler enabled by migration'; end if;
 p:=app_private.run_notification_simulation_scheduler_tick();
 if p->>'status' is distinct from 'NO_DUE' or exists(select 1 from app_private.notification_queue_events) then raise exception 'Default-disabled scheduler wrote work'; end if;
 begin perform app_private.configure_notification_simulation_schedule(i,true,59); raise exception 'Short cadence accepted'; exception when invalid_parameter_value then null; end;
 begin perform app_private.configure_notification_simulation_schedule(i,true,3601); raise exception 'Long cadence accepted'; exception when invalid_parameter_value then null; end;
 begin perform app_private.configure_notification_simulation_schedule(i,null,60); raise exception 'Null enable accepted'; exception when invalid_parameter_value then null; end;
 begin perform app_private.configure_notification_simulation_schedule(gen_random_uuid(),true,60); raise exception 'Missing tenant accepted'; exception when insufficient_privilege then null; end;
 select d.id into did from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id
 where e.institute_id=i and e.event_type='ATTENDANCE_PRESENT' and d.initial_status='QUEUED';
 if did is null then raise exception 'Retry fixture missing'; end if;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),did);
 p:=app_private.simulate_notification_dispatch(i,(q->>'reservation_id')::uuid,'TEMPORARY_REJECTION');
 if p->>'outcome' is distinct from 'REJECTED_RETRYABLE' then raise exception 'Retry fixture setup failed'; end if;
 perform set_config('msgsched.did',did::text,true);
 select count(*) into before_count from app_private.notification_queue_events;
 p:=app_private.configure_notification_simulation_schedule(i,false,60);
 p:=app_private.run_notification_simulation_scheduler_tick();
 if p->>'status' is distinct from 'NO_DUE' or (select count(*) from app_private.notification_queue_events)<>before_count then raise exception 'Disabled tenant processed'; end if;
 -- An explicitly enabled empty tenant cannot pick up another tenant's work.
 p:=app_private.configure_notification_simulation_schedule(ib,true,60);
 p:=app_private.run_notification_simulation_scheduler_tick();
 if p->>'status' is distinct from 'NO_WORK' or p->>'institute_id' is distinct from ib::text or (p->>'run_count')::bigint<>1
 or (select count(*) from app_private.notification_queue_events)<>before_count then raise exception 'Tenant scheduling isolation failed'; end if;
 perform app_private.configure_notification_simulation_schedule(ib,false,60);
 p:=app_private.configure_notification_simulation_schedule(i,true,60); due:=(p->>'next_run_at')::timestamptz;
 p:=app_private.configure_notification_simulation_schedule(i,true,60);
 if (p->>'next_run_at')::timestamptz is distinct from due then raise exception 'Repeated enable reset schedule'; end if;
end $$;
-- Inject one deterministic worker failure in the disposable CI fixture.
create function pg_temp.msg_scheduler_forced_error() returns trigger language plpgsql as $$
begin raise exception 'Synthetic worker failure' using errcode='P0001'; end $$;
create trigger msg_scheduler_forced_error before insert on app_private.notification_queue_events
for each row execute function pg_temp.msg_scheduler_forced_error();
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; p jsonb; n bigint;
begin
 select count(*) into n from app_private.notification_queue_events;
 p:=app_private.run_notification_simulation_scheduler_tick();
 if p->>'status' is distinct from 'ERROR' or p->>'error_sqlstate' is distinct from 'P0001'
 or p->'processed' is distinct from 'false'::jsonb or (select count(*) from app_private.notification_queue_events)<>n
 or not exists(select 1 from app_private.notification_simulation_schedules where institute_id=i and last_status='ERROR' and last_error_sqlstate='P0001' and run_count=1 and next_run_at>clock_timestamp()) then
  raise exception 'Error handling leaked work or lost schedule'; end if;
 p:=app_private.run_notification_simulation_scheduler_tick();
 if p->>'status' is distinct from 'NO_DUE' then raise exception 'Error hot-looped'; end if;
end $$;
drop trigger msg_scheduler_forced_error on app_private.notification_queue_events;
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; p jsonb; n bigint; k integer; drained boolean:=false;
begin
 -- Simulate successive due polls without sleeping; original retry remains not due.
 for k in 1..6 loop
  update app_private.notification_simulation_schedules set next_run_at=clock_timestamp()-interval '1 second' where institute_id=i;
  select count(*) into n from app_private.notification_queue_events;
  p:=app_private.run_notification_simulation_scheduler_tick();
  if p->'external_delivery_allowed' is distinct from 'false'::jsonb or p->>'dispatch_mode' is distinct from 'SIMULATION' or p?'destination' or p?'message_body' or p?'callback_key' or p?'signature' then raise exception 'Unsafe scheduler response'; end if;
  if p->>'status'='NO_WORK' then
   if (select count(*) from app_private.notification_queue_events)<>n then raise exception 'No-work scheduler wrote evidence'; end if;
   drained:=true; exit;
  end if;
  if p->>'status' not in ('SIMULATED','BLOCKED') or p->'processed' is distinct from 'true'::jsonb
   or (select count(*) from app_private.notification_queue_events)<>n+1 then raise exception 'Scheduler did not process one candidate'; end if;
  if (select count(*) from app_private.notification_dispatch_attempts where delivery_id=current_setting('msgsched.did')::uuid)<>1 then raise exception 'Retry ran too early'; end if;
  p:=app_private.run_notification_simulation_scheduler_tick();
  if p->>'status' is distinct from 'NO_DUE' then raise exception 'Cadence not respected'; end if;
 end loop;
 if not drained or not exists(select 1 from app_private.notification_simulation_schedules where institute_id=i and last_status='NO_WORK' and last_error_sqlstate is null and next_run_at>last_run_at) then raise exception 'Scheduler recovery/drain mismatch'; end if;
end $$;
-- Advance only the synthetic retry evidence and scheduler due time.
alter table app_private.notification_queue_events disable trigger reject_notification_queue_change;
alter table app_private.notification_dispatch_attempts disable trigger reject_notification_attempt_change;
alter table app_private.notification_dispatch_outcomes disable trigger reject_notification_outcome_change;
update app_private.notification_queue_events set recorded_at=recorded_at-interval '10 minutes',lease_until=lease_until-interval '10 minutes' where delivery_id=current_setting('msgsched.did')::uuid;
update app_private.notification_dispatch_attempts set started_at=started_at-interval '10 minutes',outcome_deadline=outcome_deadline-interval '10 minutes' where delivery_id=current_setting('msgsched.did')::uuid;
update app_private.notification_dispatch_outcomes set recorded_at=recorded_at-interval '10 minutes',retry_at=retry_at-interval '10 minutes' where attempt_id in (select id from app_private.notification_dispatch_attempts where delivery_id=current_setting('msgsched.did')::uuid);
alter table app_private.notification_queue_events enable trigger reject_notification_queue_change;
alter table app_private.notification_dispatch_attempts enable trigger reject_notification_attempt_change;
alter table app_private.notification_dispatch_outcomes enable trigger reject_notification_outcome_change;
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; p jsonb; did uuid:=current_setting('msgsched.did')::uuid; n bigint;
begin
 update app_private.notification_simulation_schedules set next_run_at=clock_timestamp()-interval '1 second' where institute_id=i;
 p:=app_private.run_notification_simulation_scheduler_tick();
 if p->>'status' is distinct from 'SIMULATED' or p->>'delivery_id' is distinct from did::text
 or not exists(select 1 from app_private.notification_delivery_state where delivery_id=did and delivery_status='SENT' and attempt_count=2)
 or exists(select 1 from app_private.notification_simulator_callbacks) then raise exception 'Due retry not processed exactly once or delivery fabricated'; end if;
 select count(*) into n from app_private.notification_queue_events;
 perform app_private.configure_notification_simulation_schedule(i,false,60);
 p:=app_private.run_notification_simulation_scheduler_tick();
 if p->>'status' is distinct from 'NO_DUE' or (select count(*) from app_private.notification_queue_events)<>n
 or not exists(select 1 from app_private.notification_simulation_schedules where institute_id=i and not enabled and next_run_at is null and last_status='SIMULATED') then raise exception 'Disable lost history or ran work'; end if;
end $$;
set local role authenticated;
do $$ begin
 begin perform app_private.run_notification_simulation_scheduler_tick(); raise exception 'Client scheduler permitted'; exception when insufficient_privilege then null; end;
 begin perform app_private.configure_notification_simulation_schedule(current_setting('attclose.ia')::uuid,true,60); raise exception 'Client config permitted'; exception when insufficient_privilege then null; end;
 begin perform 1 from app_private.notification_simulation_schedules; raise exception 'Client schedule read permitted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if has_function_privilege('anon','app_private.run_notification_simulation_scheduler_tick()','EXECUTE')
 or has_function_privilege('authenticated','app_private.run_notification_simulation_scheduler_tick()','EXECUTE')
 or has_function_privilege('anon','app_private.configure_notification_simulation_schedule(uuid,boolean,integer)','EXECUTE')
 or has_function_privilege('authenticated','app_private.configure_notification_simulation_schedule(uuid,boolean,integer)','EXECUTE')
 or has_table_privilege('anon','app_private.notification_simulation_schedules','SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
 or has_table_privilege('authenticated','app_private.notification_simulation_schedules','SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
 or exists(select 1 from pg_proc where oid in ('app_private.run_notification_simulation_scheduler_tick()'::regprocedure,'app_private.configure_notification_simulation_schedule(uuid,boolean,integer)'::regprocedure) and prosecdef)
 or not exists(select 1 from pg_class where oid='app_private.notification_simulation_schedules'::regclass and relrowsecurity) then raise exception 'Scheduler privilege mismatch'; end if;
end $$;
select 'MSG-04.2 simulation scheduler assertions completed' as test_result;
rollback;
