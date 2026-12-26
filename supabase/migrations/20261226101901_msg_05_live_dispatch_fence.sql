-- MSG-05.2: private Notify.lk test dispatch authorization and outcome evidence.
-- No network, Edge endpoint, scheduler activation, credentials, or seeded permissions.
-- One approved destination per explicitly configured institute; no historical replay.
create table app_private.notification_live_test_config (
 institute_id uuid primary key references public.institutes(id) on delete restrict,
 destination text not null check(destination ~ '^\+947[0-9]{8}$'),
 sender_id text not null check(sender_id='NotifyDEMO'),
 max_attempts integer not null check(max_attempts between 1 and 20),
 enabled_at timestamptz not null default clock_timestamp() check(isfinite(enabled_at)),
 disabled_at timestamptz check(isfinite(disabled_at) and disabled_at>=enabled_at)
);
alter table app_private.notification_live_test_config enable row level security;
revoke all on app_private.notification_live_test_config from public,anon,authenticated;

alter table app_private.notification_dispatch_attempts
 drop constraint notification_dispatch_attempts_dispatch_mode_check;
alter table app_private.notification_dispatch_attempts
 add constraint notification_dispatch_attempts_dispatch_mode_check check(dispatch_mode in ('SIMULATION','NOTIFY_LK'));
create table app_private.notification_live_outcomes (
 attempt_id uuid primary key,
 institute_id uuid not null,
 outcome text not null check(outcome in ('ACCEPTED','UNKNOWN','NOT_ATTEMPTED')),
 recorded_at timestamptz not null default clock_timestamp() check(isfinite(recorded_at)),
 foreign key(institute_id,attempt_id) references app_private.notification_dispatch_attempts(institute_id,id) on delete restrict
);
alter table app_private.notification_live_outcomes enable row level security;
revoke all on app_private.notification_live_outcomes from public,anon,authenticated;
create trigger reject_notification_live_outcome_change before update or delete on app_private.notification_live_outcomes
 for each row execute function app_private.reject_notification_evidence_change();
create trigger reject_notification_live_outcome_truncate before truncate on app_private.notification_live_outcomes
 for each statement execute function app_private.reject_notification_evidence_change();

-- Configuration is a one-shot test authorization, not a tenant-editable setting.
-- No renewal or number/budget substitution through this interface. Disable is final.
create function app_private.configure_notify_lk_test(target_institute_id uuid, target_destination text, target_max_attempts integer)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
begin
 if target_destination is null or target_destination !~ '^\+947[0-9]{8}$'
 or target_max_attempts is null or target_max_attempts not between 1 and 20 then
 raise exception 'Invalid live test configuration' using errcode='22023'; end if;
 perform 1 from public.institutes i where i.id=target_institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 if exists(select 1 from app_private.notification_simulation_schedules s where s.institute_id=target_institute_id and s.enabled) then
 raise exception 'Disable simulation schedule first' using errcode='55000'; end if;
 if exists(select 1 from app_private.notification_live_test_config c where c.institute_id=target_institute_id) then
 raise exception 'Live test already configured' using errcode='55000'; end if;
 insert into app_private.notification_live_test_config(institute_id,destination,sender_id,max_attempts)
 values(target_institute_id,target_destination,'NotifyDEMO',target_max_attempts);
 return jsonb_build_object('status','CONFIGURED','max_attempts',target_max_attempts,'dispatch_mode','NOTIFY_LK');
end $$;
revoke all on function app_private.configure_notify_lk_test(uuid,text,integer) from public,anon,authenticated;

create function app_private.disable_notify_lk_test(target_institute_id uuid)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
begin
 perform 1 from public.institutes i where i.id=target_institute_id for update;
 if not found then return jsonb_build_object('status','NOT_CONFIGURED'); end if;
 update app_private.notification_live_test_config c set disabled_at=clock_timestamp()
 where c.institute_id=target_institute_id and c.disabled_at is null;
 return jsonb_build_object('status',case when exists(select 1 from app_private.notification_live_test_config c where c.institute_id=target_institute_id)
 then 'DISABLED' else 'NOT_CONFIGURED' end);
end $$;
revoke all on function app_private.disable_notify_lk_test(uuid) from public,anon,authenticated;

-- Prevent the existing scheduler from switching a live-test institute back to simulation.
create function app_private.guard_notify_lk_simulation_schedule() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 perform 1 from public.institutes i where i.id=new.institute_id for update;
 if new.enabled and exists(select 1 from app_private.notification_live_test_config c where c.institute_id=new.institute_id) then
 raise exception 'Live-test institute cannot simulate' using errcode='55000'; end if;
 return new;
end $$;
revoke all on function app_private.guard_notify_lk_simulation_schedule() from public,anon,authenticated;
create trigger guard_notify_lk_simulation_schedule before insert or update on app_private.notification_simulation_schedules
 for each row execute function app_private.guard_notify_lk_simulation_schedule();

-- Check under the same institute lock as business writes. The caller must never
-- release an attempt or retry a possibly accepted submission.
create function app_private.notify_lk_test_eligible(i uuid,did uuid)
returns boolean language sql volatile security invoker set search_path='' as $$
 select exists(
 select 1 from app_private.notification_live_test_config c
 join app_private.notification_deliveries d on d.institute_id=c.institute_id and d.id=did
 join app_private.notification_events e on e.institute_id=d.institute_id and e.id=d.event_id
 where c.institute_id=i and c.disabled_at is null
 and d.initial_status='QUEUED' and d.channel='SMS' and d.destination=c.destination
 and d.captured_at>=c.enabled_at and e.occurred_at>=c.enabled_at
 and (e.requested_sms_sender is null or e.requested_sms_sender=c.sender_id)
 and length(d.message_body) between 1 and 621 and btrim(d.message_body)<>''
 and d.message_body !~ '[^ -~\r\n]' and position(chr(96) in d.message_body)=0
 and not exists(select 1 from app_private.notification_dispatch_attempts a where a.institute_id=i and a.delivery_id=did)
 and (select count(*) from app_private.notification_dispatch_attempts a where a.institute_id=i and a.dispatch_mode='NOTIFY_LK')<c.max_attempts
 )
$$;
revoke all on function app_private.notify_lk_test_eligible(uuid,uuid) from public,anon,authenticated;

-- Additional trigger leaves the established reservation/consent/attempt trigger intact.
create function app_private.guard_notify_lk_attempt_mode() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 perform 1 from public.institutes i where i.id=new.institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 if new.dispatch_mode='SIMULATION' and exists(select 1 from app_private.notification_live_test_config c where c.institute_id=new.institute_id) then
 raise exception 'Live-test institute cannot simulate' using errcode='55000'; end if;
 if new.dispatch_mode='NOTIFY_LK' and (new.attempt_number<>1 or not app_private.notify_lk_test_eligible(new.institute_id,new.delivery_id)) then
 raise exception 'Live dispatch not authorized' using errcode='23514'; end if;
 return new;
end $$;
revoke all on function app_private.guard_notify_lk_attempt_mode() from public,anon,authenticated;
create trigger guard_notify_lk_attempt_mode before insert on app_private.notification_dispatch_attempts
 for each row execute function app_private.guard_notify_lk_attempt_mode();

-- Reject any attempt to fabricate simulated evidence for a live attempt.
create function app_private.guard_notify_lk_outcome_mode() returns trigger
language plpgsql security invoker set search_path='' as $$
declare mode text;
begin
 perform 1 from public.institutes i where i.id=new.institute_id for update;
 select a.dispatch_mode into mode from app_private.notification_dispatch_attempts a where a.institute_id=new.institute_id and a.id=new.attempt_id;
 if mode is distinct from (case when tg_table_name='notification_live_outcomes' then 'NOTIFY_LK' else 'SIMULATION' end) then
 raise exception 'Dispatch outcome mode mismatch' using errcode='23514'; end if;
 new.recorded_at:=clock_timestamp();
 return new;
end $$;
revoke all on function app_private.guard_notify_lk_outcome_mode() from public,anon,authenticated;
create trigger guard_notify_lk_simulation_outcome before insert on app_private.notification_dispatch_outcomes
 for each row execute function app_private.guard_notify_lk_outcome_mode();
create trigger guard_notify_lk_live_outcome before insert on app_private.notification_live_outcomes
 for each row execute function app_private.guard_notify_lk_outcome_mode();

-- One exact delivery, one committed attempt, one authorization response.
-- No API endpoint in this migration. Trusted caller MUST commit successfully
-- and check deadline before network I/O. No payload on replay or blocked path.
create function app_private.claim_notify_lk_test_delivery(target_institute_id uuid,target_delivery_id uuid)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare q jsonb; a app_private.notification_dispatch_attempts%rowtype; d app_private.notification_deliveries%rowtype;
begin
 if target_institute_id is null or target_delivery_id is null then raise exception 'Exact tenant and delivery required' using errcode='22023'; end if;
 perform 1 from public.institutes i where i.id=target_institute_id and i.status='ACTIVE' for update;
 if not found then return jsonb_build_object('status','NOT_AUTHORIZED','may_send',false); end if;
 if not app_private.notify_lk_test_eligible(target_institute_id,target_delivery_id) then
 return jsonb_build_object('status','NOT_AUTHORIZED','may_send',false); end if;
 q:=app_private.reserve_notification_delivery(target_institute_id,gen_random_uuid(),target_delivery_id);
 if q->>'status'='BLOCKED' then return jsonb_build_object('status','BLOCKED','may_send',false,'failure_code',q->>'failure_code'); end if;
 if q->>'status' is distinct from 'RESERVED' or q->'usable' is distinct from 'true'::jsonb then
 return jsonb_build_object('status','NO_WORK','may_send',false); end if;
 select x.* into strict d from app_private.notification_deliveries x where x.institute_id=target_institute_id and x.id=target_delivery_id;
 insert into app_private.notification_dispatch_attempts(institute_id,delivery_id,reservation_id,attempt_number,dispatch_mode,outcome_deadline)
 values(target_institute_id,target_delivery_id,(q->>'reservation_id')::uuid,1,'NOTIFY_LK',clock_timestamp()+interval '2 minutes')
 returning * into a;
 return jsonb_build_object('status','STARTED','may_send',true,'attempt_id',a.id,'delivery_id',d.id,
 'institute_id',a.institute_id,'dispatch_mode',a.dispatch_mode,'outcome_deadline',a.outcome_deadline,
 'destination',d.destination,'message_body',d.message_body,'sender_id','NotifyDEMO');
end $$;
revoke all on function app_private.claim_notify_lk_test_delivery(uuid,uuid) from public,anon,authenticated;

-- Exact outcome replay is safe. UNKNOWN and NOT_ATTEMPTED are terminal for
-- this test slice; no automatic or manual retry until provider semantics exist.
-- Accept evidence after disable/suspension; never release a payload again.
create function app_private.record_notify_lk_test_outcome(target_institute_id uuid,target_attempt_id uuid,target_outcome text)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare a app_private.notification_dispatch_attempts%rowtype; o app_private.notification_live_outcomes%rowtype; created boolean:=false;
begin
 if target_outcome is null or target_outcome not in ('ACCEPTED','UNKNOWN','NOT_ATTEMPTED') then
 raise exception 'Unsupported live outcome' using errcode='22023'; end if;
 perform 1 from public.institutes i where i.id=target_institute_id for update;
 select x.* into a from app_private.notification_dispatch_attempts x where x.institute_id=target_institute_id and x.id=target_attempt_id and x.dispatch_mode='NOTIFY_LK';
 if not found then return jsonb_build_object('status','ATTEMPT_NOT_FOUND','created',false); end if;
 select x.* into o from app_private.notification_live_outcomes x where x.institute_id=target_institute_id and x.attempt_id=a.id;
 if found then
 if o.outcome is distinct from target_outcome then raise exception 'Live outcome conflict' using errcode='22023'; end if;
 else
 insert into app_private.notification_live_outcomes(attempt_id,institute_id,outcome) values(a.id,a.institute_id,target_outcome) returning * into o;
 created:=true;
 end if;
 return jsonb_build_object('status','RECORDED','created',created,'attempt_id',a.id,'outcome',o.outcome,'dispatch_mode','NOTIFY_LK','provider_reference',null);
end $$;
revoke all on function app_private.record_notify_lk_test_outcome(uuid,uuid,text) from public,anon,authenticated;

-- No client or service-role REST access to live payloads; a future dedicated
-- trusted worker role/connection must be separately reviewed. CI lacks service_role.
do $$
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
 execute 'revoke all on app_private.notification_live_test_config,app_private.notification_live_outcomes from service_role';
 execute 'revoke all on function app_private.configure_notify_lk_test(uuid,text,integer),app_private.disable_notify_lk_test(uuid),app_private.notify_lk_test_eligible(uuid,uuid),app_private.claim_notify_lk_test_delivery(uuid,uuid),app_private.record_notify_lk_test_outcome(uuid,uuid,text),app_private.guard_notify_lk_simulation_schedule(),app_private.guard_notify_lk_attempt_mode(),app_private.guard_notify_lk_outcome_mode() from service_role';
 end if;
end $$;

create or replace view app_private.notification_delivery_state with (security_invoker=true) as
select d.institute_id,d.id as delivery_id,
 case when q.action='BLOCKED' then 'FAILED'
 when m.id is not null and m.previous_attempt_id=a.id then 'QUEUED'
 when cb.id is not null then cb.reported_status
 when o.outcome='ACCEPTED' then 'SENT'
 when o.outcome in ('REJECTED_FINAL','UNKNOWN') or (o.outcome='REJECTED_RETRYABLE' and o.retry_at is null)
 or (a.id is not null and o.attempt_id is null and a.outcome_deadline<=statement_timestamp()) then 'FAILED'
 else d.initial_status end as delivery_status,
 case when q.action='BLOCKED' then q.failure_code
 when m.id is not null and m.previous_attempt_id=a.id then null
 when cb.reported_status='FAILED' then 'PROVIDER_DELIVERY_FAILED'
 when cb.reported_status='DELIVERED' then null
 when sim.scenario='INSUFFICIENT_BALANCE' then 'INSUFFICIENT_BALANCE'
 when o.outcome='REJECTED_RETRYABLE' and o.retry_at is null then 'RETRY_LIMIT_REACHED'
 when o.failure_code is not null then o.failure_code
 when a.id is not null and o.attempt_id is null and a.outcome_deadline<=statement_timestamp() then 'OUTCOME_UNCERTAIN'
 else d.initial_failure_code end as failure_code,
 coalesce(a.attempt_number,d.initial_attempt_count) as attempt_count,
 coalesce(o.provider_reference,d.initial_provider_reference) as provider_reference,
 case when q.action='BLOCKED' then q.recorded_at
 when m.id is not null and m.previous_attempt_id=a.id then m.requested_at
 when cb.id is not null then cb.received_at
 when o.attempt_id is not null then o.recorded_at
 when a.id is not null and a.outcome_deadline<=statement_timestamp() then a.outcome_deadline
 else coalesce(a.started_at,d.captured_at) end as status_at
from app_private.notification_deliveries d
left join lateral (select x.action,x.failure_code,x.recorded_at from app_private.notification_queue_events x where x.institute_id=d.institute_id and x.delivery_id=d.id order by x.version desc limit 1) q on true
left join lateral (select x.* from app_private.notification_dispatch_attempts x where x.institute_id=d.institute_id and x.delivery_id=d.id order by x.attempt_number desc limit 1) a on true
left join lateral (
 select x.attempt_id,x.outcome,x.failure_code,x.provider_reference,x.retry_at,x.recorded_at
 from app_private.notification_dispatch_outcomes x where a.dispatch_mode='SIMULATION' and x.institute_id=a.institute_id and x.attempt_id=a.id
 union all
 select x.attempt_id,case when x.outcome='NOT_ATTEMPTED' then 'REJECTED_FINAL' else x.outcome end,
 case x.outcome when 'UNKNOWN' then 'OUTCOME_UNCERTAIN' when 'NOT_ATTEMPTED' then 'LIVE_NOT_ATTEMPTED' end,
 null::text,null::timestamptz,x.recorded_at
 from app_private.notification_live_outcomes x where a.dispatch_mode='NOTIFY_LK' and x.institute_id=a.institute_id and x.attempt_id=a.id
) o on true
left join app_private.notification_manual_resends m on m.institute_id=d.institute_id and m.delivery_id=d.id
left join app_private.notification_simulator_runs sim on sim.institute_id=a.institute_id and sim.attempt_id=a.id
left join lateral (select x.id,x.reported_status,x.received_at from app_private.notification_simulator_callbacks x
 where x.institute_id=a.institute_id and x.attempt_id=a.id and x.disposition='APPLIED' order by x.received_at,x.id limit 1) cb on true;
revoke all on app_private.notification_delivery_state from public,anon,authenticated;

create or replace function app_private.notification_manual_resend_failure(i uuid,did uuid,expected_attempt uuid)
returns text language plpgsql volatile security invoker set search_path='' as $$
declare a app_private.notification_dispatch_attempts%rowtype; o app_private.notification_dispatch_outcomes%rowtype; q app_private.notification_queue_events%rowtype; d app_private.notification_deliveries%rowtype; invalid text;
begin
 select x.* into d from app_private.notification_deliveries x where x.institute_id=i and x.id=did;
 if d.id is null then return 'NOTIFICATION_NOT_FOUND'; end if;
 if exists(select 1 from app_private.notification_manual_resends m where m.institute_id=i and m.delivery_id=did) then return 'MANUAL_RESEND_LIMIT_REACHED'; end if;
 select x.* into a from app_private.notification_dispatch_attempts x where x.institute_id=i and x.delivery_id=did order by x.attempt_number desc limit 1;
 if a.id is null then return 'NOT_ELIGIBLE'; end if;
 if a.id is distinct from expected_attempt then return 'ATTEMPT_CHANGED'; end if;
 if a.dispatch_mode='NOTIFY_LK' then
  return case when exists(select 1 from app_private.notification_live_outcomes l where l.institute_id=i and l.attempt_id=a.id and l.outcome='ACCEPTED') then 'ALREADY_ACCEPTED' else 'OUTCOME_UNCERTAIN' end;
 end if;
 select x.* into o from app_private.notification_dispatch_outcomes x where x.institute_id=i and x.attempt_id=a.id;
 if o.attempt_id is null or o.outcome='UNKNOWN' then return 'OUTCOME_UNCERTAIN'; end if;
 if o.outcome='ACCEPTED' then return 'ALREADY_ACCEPTED'; end if;
 if not (o.outcome='REJECTED_FINAL' or (o.outcome='REJECTED_RETRYABLE' and o.retry_at is null and a.attempt_number=3)) then return 'AUTOMATIC_RETRY_PENDING'; end if;
 select x.* into q from app_private.notification_queue_events x where x.institute_id=i and x.delivery_id=did order by x.version desc limit 1;
 if d.initial_status<>'QUEUED' or q.action='BLOCKED' then return 'NOT_ELIGIBLE'; end if;
 invalid:=app_private.notification_reservation_failure(i,did);
 return invalid;
end $$;
revoke all on function app_private.notification_manual_resend_failure(uuid,uuid,uuid) from public,anon,authenticated;

create or replace function app_private.get_notification_details(target_institute_id uuid,target_delivery_id uuid)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare result jsonb; latest_attempt uuid; mode text; m app_private.notification_manual_resends%rowtype; invalid text;
begin
 perform app_private.lock_people_actor(target_institute_id,'NOTIFICATION_MANAGE');
 if target_delivery_id is null then raise exception 'Notification delivery not found' using errcode='22023',detail='NOTIFICATION_NOT_FOUND'; end if;
 select to_jsonb(h)||jsonb_build_object('initial_status',d.initial_status,'initial_failure_code',d.initial_failure_code,
 'initial_attempt_count',d.initial_attempt_count,'sms',d.sms_metadata,
 'contact_verified_at',d.recipient_snapshot->'contact_verified_at','permission_recorded_at',d.recipient_snapshot->'permission_recorded_at')
 into result from app_private.notification_history_rows(target_institute_id) h
 join app_private.notification_deliveries d on d.institute_id=target_institute_id and d.id=h.delivery_id
 where h.delivery_id=target_delivery_id;
 if result is null then raise exception 'Notification delivery not found' using errcode='22023',detail='NOTIFICATION_NOT_FOUND'; end if;
 select a.id,a.dispatch_mode into latest_attempt,mode from app_private.notification_dispatch_attempts a where a.institute_id=target_institute_id and a.delivery_id=target_delivery_id order by a.attempt_number desc limit 1;
 select x.* into m from app_private.notification_manual_resends x where x.institute_id=target_institute_id and x.delivery_id=target_delivery_id;
 invalid:=app_private.notification_manual_resend_failure(target_institute_id,target_delivery_id,latest_attempt);
 return result||jsonb_build_object('latest_attempt_id',latest_attempt,'dispatch_mode',mode,'can_request_resend',invalid is null,'resend_block_reason',invalid,
 'manual_resend_id',m.id,'manual_resend_requested_at',m.requested_at,'manual_resend_requested_by_membership_id',m.requested_by_membership_id);
end $$;
revoke all on function app_private.get_notification_details(uuid,uuid) from public,anon,authenticated;
grant execute on function app_private.get_notification_details(uuid,uuid) to authenticated;
