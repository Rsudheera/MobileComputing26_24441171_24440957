-- MSG-04.1: append to the MSG-02.1 fixture within the same rollback transaction.
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; ib uuid:=current_setting('attclose.ib')::uuid;
 present_d uuid; absent_d uuid; p jsonb; q jsonb; n integer; k integer; drained boolean:=false;
 before_events jsonb; before_deliveries jsonb; audit_count bigint;
begin
 if current_database()<>'cls02_ci' or (select count(*) from app_private.notification_events)<>9 then raise exception 'Worker CI fixture missing'; end if;
 select d.id into present_d from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.institute_id=i and e.event_type='ATTENDANCE_PRESENT' and d.initial_status='QUEUED';
 select d.id into absent_d from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.institute_id=i and e.event_type='ATTENDANCE_ABSENT' and d.initial_status='QUEUED';
 if num_nonnulls(present_d,absent_d)<>2 then raise exception 'Attendance fixture missing'; end if;
 select jsonb_agg(to_jsonb(x) order by x.id) into before_events from app_private.notification_events x;
 select jsonb_agg(to_jsonb(x) order by x.id) into before_deliveries from app_private.notification_deliveries x;
 select count(*) into audit_count from public.audit_events;
 begin perform app_private.run_notification_simulation_step(i,'LIVE'); raise exception 'Live mode accepted'; exception when invalid_parameter_value then null; end;
 begin perform app_private.run_notification_simulation_step(null,'ACCEPTED'); raise exception 'Null institute accepted'; exception when invalid_parameter_value then null; end;
 begin perform app_private.run_notification_simulation_step(i,null); raise exception 'Null scenario accepted'; exception when invalid_parameter_value then null; end;
 p:=app_private.run_notification_simulation_step(gen_random_uuid(),'ACCEPTED');
 if p->>'status'<>'NO_ACTIVE_INSTITUTE' or p->'processed' is distinct from 'false'::jsonb then raise exception 'Unknown tenant not skipped'; end if;
 p:=app_private.run_notification_simulation_step(ib,'ACCEPTED');
 if p->>'status'<>'NO_WORK' or p->'processed' is distinct from 'false'::jsonb then raise exception 'Foreign tenant work leaked'; end if;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),absent_d);
 if q->>'status'<>'RESERVED' then raise exception 'Expected live lease'; end if;
 perform set_config('msgworker.present',present_d::text,true);
 perform set_config('msgworker.absent',absent_d::text,true);
 perform set_config('msgworker.lease',q->>'reservation_id',true);
 -- Each step consumes at most one candidate. Live reservations, suppressed and
 -- initially failed deliveries, and not-yet-due retries must be skipped.
 for k in 1..6 loop
  select count(*) into n from app_private.notification_queue_events;
  p:=app_private.run_notification_simulation_step(i,'TEMPORARY_REJECTION');
  if p->'external_delivery_allowed' is distinct from 'false'::jsonb or p->>'dispatch_mode'<>'SIMULATION' or p?'destination' or p?'message_body' or p?'callback_key' then raise exception 'Unsafe worker result'; end if;
  if p->>'status'='NO_WORK' then
   if (select count(*) from app_private.notification_queue_events)<>n then raise exception 'No-work tick wrote evidence'; end if;
   drained:=true; exit;
  end if;
  if p->>'status' not in ('BLOCKED','SIMULATED') or p->'processed' is distinct from 'true'::jsonb or (p->>'delivery_id')::uuid=absent_d
    or (select count(*) from app_private.notification_queue_events)<>n+1 then raise exception 'Worker did not process exactly one eligible delivery'; end if;
  if p->>'status'='SIMULATED' and (p->>'outcome'<>'REJECTED_RETRYABLE' or (p->>'retry_at')::timestamptz<=clock_timestamp()) then raise exception 'Retry not scheduled'; end if;
 end loop;
 if not drained then raise exception 'Bounded fixture not drained'; end if;
 if not exists(select 1 from app_private.notification_dispatch_attempts a join app_private.notification_dispatch_outcomes o on o.attempt_id=a.id where a.delivery_id=present_d and a.attempt_number=1 and o.outcome='REJECTED_RETRYABLE')
 or exists(select 1 from app_private.notification_dispatch_attempts where delivery_id=absent_d)
 or not exists(select 1 from app_private.notification_queue_events where failure_code='RECIPIENT_CHANGED' and action='BLOCKED')
 or exists(select 1 from app_private.notification_dispatch_attempts a join app_private.notification_deliveries d on d.id=a.delivery_id where d.initial_status<>'QUEUED') then raise exception 'Eligibility or blocking mismatch'; end if;
 if (select jsonb_agg(to_jsonb(x) order by x.id) from app_private.notification_events x) is distinct from before_events
 or (select jsonb_agg(to_jsonb(x) order by x.id) from app_private.notification_deliveries x) is distinct from before_deliveries
 or (select count(*) from public.audit_events)<>audit_count then raise exception 'Worker rewrote source evidence'; end if;
end $$;
-- Age only the two intended test leases and the present retry, without sleeping.
alter table app_private.notification_queue_events disable trigger reject_notification_queue_change;
alter table app_private.notification_dispatch_attempts disable trigger reject_notification_attempt_change;
alter table app_private.notification_dispatch_outcomes disable trigger reject_notification_outcome_change;
update app_private.notification_queue_events set recorded_at=recorded_at-interval '10 minutes',lease_until=lease_until-interval '10 minutes'
where delivery_id=current_setting('msgworker.present')::uuid or id=current_setting('msgworker.lease')::uuid;
update app_private.notification_dispatch_attempts set started_at=started_at-interval '10 minutes',outcome_deadline=outcome_deadline-interval '10 minutes' where delivery_id=current_setting('msgworker.present')::uuid;
update app_private.notification_dispatch_outcomes set recorded_at=recorded_at-interval '10 minutes',retry_at=retry_at-interval '10 minutes'
where attempt_id in (select id from app_private.notification_dispatch_attempts where delivery_id=current_setting('msgworker.present')::uuid);
alter table app_private.notification_queue_events enable trigger reject_notification_queue_change;
alter table app_private.notification_dispatch_attempts enable trigger reject_notification_attempt_change;
alter table app_private.notification_dispatch_outcomes enable trigger reject_notification_outcome_change;
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; p jsonb; k integer; did uuid;
begin
 for k in 1..2 loop
  p:=app_private.run_notification_simulation_step(i,'ACCEPTED');
  did:=(p->>'delivery_id')::uuid;
  if p->>'status' is distinct from 'SIMULATED' or p->>'outcome' is distinct from 'ACCEPTED' or did is null or did not in (current_setting('msgworker.present')::uuid,current_setting('msgworker.absent')::uuid)
  or (p->>'attempt_number')::integer is distinct from (case when did=current_setting('msgworker.present')::uuid then 2 else 1 end) then raise exception 'Due retry or expired reservation not processed'; end if;
 end loop;
 p:=app_private.run_notification_simulation_step(i,'ACCEPTED');
 if p->>'status'<>'NO_WORK' then raise exception 'Accepted delivery processed twice'; end if;
 if (select count(*) from app_private.notification_delivery_state where delivery_status='SENT' and delivery_id in (current_setting('msgworker.present')::uuid,current_setting('msgworker.absent')::uuid))<>2
 or exists(select 1 from app_private.notification_simulator_callbacks) then raise exception 'Worker fabricated delivery or callback'; end if;
end $$;
set local role authenticated;
do $$ begin
 begin perform app_private.run_notification_simulation_step(current_setting('attclose.ia')::uuid,'ACCEPTED'); raise exception 'Client worker allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if has_function_privilege('anon','app_private.run_notification_simulation_step(uuid,text)','EXECUTE')
 or has_function_privilege('authenticated','app_private.run_notification_simulation_step(uuid,text)','EXECUTE')
 or exists(select 1 from pg_proc where oid='app_private.run_notification_simulation_step(uuid,text)'::regprocedure and prosecdef) then raise exception 'Worker privilege mismatch'; end if;
end $$;
select 'MSG-04.1 simulation worker assertions completed' as test_result;
rollback;
