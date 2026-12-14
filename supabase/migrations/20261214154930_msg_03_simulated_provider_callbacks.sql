-- MSG-03.4 / MSG-03.5: private deterministic simulator and authenticated
-- synthetic callback ledger. No HTTP, provider credentials or live sending.
create table app_private.notification_simulator_runs (
 attempt_id uuid primary key,
 institute_id uuid not null,
 scenario text not null check(scenario in ('ACCEPTED','TEMPORARY_REJECTION','PERMANENT_REJECTION','INSUFFICIENT_BALANCE','TIMEOUT')),
 callback_key bytea,
 created_at timestamptz not null default clock_timestamp() check(isfinite(created_at)),
 unique(institute_id,attempt_id),
 foreign key(institute_id,attempt_id) references app_private.notification_dispatch_attempts(institute_id,id) on delete restrict,
 check((scenario='ACCEPTED' and callback_key is not null and octet_length(callback_key)=32)
 or (scenario<>'ACCEPTED' and callback_key is null))
);
create table app_private.notification_simulator_callbacks (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null,
 attempt_id uuid not null,
 callback_event_id uuid not null,
 provider_reference text not null check(provider_reference ~ '^SIM-[0-9A-F]{32}$'),
 reported_status text not null check(reported_status in ('SENT','DELIVERED','FAILED')),
 event_epoch bigint not null check(event_epoch between 946684800 and 4102444800),
 disposition text not null check(disposition in ('APPLIED','NO_CHANGE','IGNORED_TERMINAL')),
 received_at timestamptz not null default clock_timestamp() check(isfinite(received_at)),
 unique(institute_id,callback_event_id),
 foreign key(institute_id,attempt_id) references app_private.notification_simulator_runs(institute_id,attempt_id) on delete restrict,
 check(disposition<>'APPLIED' or reported_status in ('DELIVERED','FAILED'))
);
create unique index notification_simulator_one_terminal_idx on app_private.notification_simulator_callbacks(institute_id,attempt_id) where disposition='APPLIED';
create index notification_simulator_callback_attempt_idx on app_private.notification_simulator_callbacks(institute_id,attempt_id,received_at,id);
alter table app_private.notification_simulator_runs enable row level security;
alter table app_private.notification_simulator_callbacks enable row level security;
revoke all on app_private.notification_simulator_runs,app_private.notification_simulator_callbacks from public,anon,authenticated;
create trigger reject_notification_simulator_run_change before update or delete on app_private.notification_simulator_runs for each row execute function app_private.reject_notification_evidence_change();
create trigger reject_notification_simulator_run_truncate before truncate on app_private.notification_simulator_runs for each statement execute function app_private.reject_notification_evidence_change();
create trigger reject_notification_simulator_callback_change before update or delete on app_private.notification_simulator_callbacks for each row execute function app_private.reject_notification_evidence_change();
create trigger reject_notification_simulator_callback_truncate before truncate on app_private.notification_simulator_callbacks for each statement execute function app_private.reject_notification_evidence_change();

create function app_private.notification_simulator_outcome(scenario text)
returns text language sql immutable security invoker set search_path='' as $$
 select case scenario when 'ACCEPTED' then 'ACCEPTED' when 'TEMPORARY_REJECTION' then 'REJECTED_RETRYABLE'
 when 'PERMANENT_REJECTION' then 'REJECTED_FINAL' when 'INSUFFICIENT_BALANCE' then 'REJECTED_FINAL' when 'TIMEOUT' then 'UNKNOWN' end
$$;
revoke all on function app_private.notification_simulator_outcome(text) from public,anon,authenticated;

create function app_private.guard_notification_simulator_run() returns trigger
language plpgsql security invoker set search_path='' as $$
declare o app_private.notification_dispatch_outcomes%rowtype;
begin
 perform 1 from public.institutes i where i.id=new.institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 select x.* into o from app_private.notification_dispatch_outcomes x where x.institute_id=new.institute_id and x.attempt_id=new.attempt_id;
 if o.attempt_id is null or o.outcome is distinct from app_private.notification_simulator_outcome(new.scenario) then
 raise exception 'Simulator outcome mismatch' using errcode='23514',detail='NOTIFICATION_SIMULATOR_STATE'; end if;
 new.created_at:=clock_timestamp();
 new.callback_key:=case when new.scenario='ACCEPTED' then extensions.gen_random_bytes(32) end;
 return new;
end $$;
revoke all on function app_private.guard_notification_simulator_run() from public,anon,authenticated;
create trigger guard_notification_simulator_run before insert on app_private.notification_simulator_runs for each row execute function app_private.guard_notification_simulator_run();

-- Trusted worker adapter. Reserve first using the existing queue interface.
-- Begin and simulate in ONE transaction (no external I/O). Exact reservation
-- replay cannot run a new simulation or attach to a manually started attempt.
create function app_private.simulate_notification_dispatch(target_institute_id uuid,target_reservation_id uuid,target_scenario text)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare started jsonb; run app_private.notification_simulator_runs%rowtype;
 o app_private.notification_dispatch_outcomes%rowtype; aid uuid; expected_outcome text; created boolean:=false;
begin
 expected_outcome:=app_private.notification_simulator_outcome(target_scenario);
 if expected_outcome is null or target_reservation_id is null then
 raise exception 'Invalid simulation request' using errcode='22023',detail='INVALID_NOTIFICATION_SIMULATION'; end if;
 started:=app_private.begin_notification_dispatch(target_institute_id,target_reservation_id);
 if started->>'status' not in ('STARTED','EXISTING') then return started||jsonb_build_object('external_delivery_allowed',false); end if;
 aid:=(started->>'attempt_id')::uuid;
 if started->>'status'='EXISTING' then
  select x.* into run from app_private.notification_simulator_runs x where x.institute_id=target_institute_id and x.attempt_id=aid;
  if run.attempt_id is null then return jsonb_build_object('status','ATTEMPT_FENCED','created',false,'attempt_id',aid,'external_delivery_allowed',false); end if;
  if run.scenario is distinct from target_scenario then raise exception 'Simulation request conflict' using errcode='22023',detail='NOTIFICATION_SIMULATION_CONFLICT'; end if;
 else
  perform app_private.record_notification_simulation_outcome(target_institute_id,aid,expected_outcome);
  insert into app_private.notification_simulator_runs(attempt_id,institute_id,scenario) values(aid,target_institute_id,target_scenario) returning * into run;
  created:=true;
 end if;
 select x.* into o from app_private.notification_dispatch_outcomes x where x.institute_id=target_institute_id and x.attempt_id=aid;
 return jsonb_build_object('status',case when created then 'SIMULATED' else 'EXISTING' end,'created',created,
 'attempt_id',aid,'attempt_number',(started->>'attempt_number')::integer,'scenario',run.scenario,'outcome',o.outcome,
 'failure_code',case when run.scenario='INSUFFICIENT_BALANCE' then 'INSUFFICIENT_BALANCE' else o.failure_code end,
 'retry_at',o.retry_at,'provider_reference',o.provider_reference,'dispatch_mode','SIMULATION','external_delivery_allowed',false);
end $$;
revoke all on function app_private.simulate_notification_dispatch(uuid,uuid,text) from public,anon,authenticated;

-- Domain-separated fixed-shape synthetic signature, not a real provider's
-- webhook protocol. All fields bound to the exact tenant/attempt/reference.
create function app_private.notification_simulator_signature(i uuid,aid uuid,ref text,eid uuid,reported text,epoch bigint,key_bytes bytea)
returns bytea language sql immutable security invoker set search_path='' as $$
 select extensions.hmac(convert_to('MSG-SIM-CALLBACK-V1|'||i::text||'|'||aid::text||'|'||ref||'|'||eid::text||'|'||reported||'|'||epoch::text,'UTF8'),key_bytes,'sha256')
$$;
revoke all on function app_private.notification_simulator_signature(uuid,uuid,text,uuid,text,bigint,bytea) from public,anon,authenticated;

-- Trusted simulator-only signer. Never return the per-attempt key or contact.
-- Caller supplies a stable callback event ID and status; time is server-owned.
create function app_private.build_simulated_notification_callback(target_institute_id uuid,target_attempt_id uuid,target_callback_event_id uuid,target_status text)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare r app_private.notification_simulator_runs%rowtype; ref text; epoch bigint;
begin
 if target_callback_event_id is null or target_status is null or target_status not in ('SENT','DELIVERED','FAILED') then
 raise exception 'Invalid synthetic callback' using errcode='22023',detail='INVALID_NOTIFICATION_CALLBACK'; end if;
 select x.* into r from app_private.notification_simulator_runs x where x.institute_id=target_institute_id and x.attempt_id=target_attempt_id and x.scenario='ACCEPTED';
 select o.provider_reference into ref from app_private.notification_dispatch_outcomes o where o.institute_id=target_institute_id and o.attempt_id=target_attempt_id and o.outcome='ACCEPTED';
 if r.attempt_id is null or ref is null then raise exception 'Simulation callback source not found' using errcode='22023',detail='INVALID_NOTIFICATION_CALLBACK'; end if;
 epoch:=floor(extract(epoch from clock_timestamp()))::bigint;
 return jsonb_build_object('institute_id',target_institute_id,'attempt_id',target_attempt_id,'provider_reference',ref,
 'callback_event_id',target_callback_event_id,'reported_status',target_status,'event_epoch',epoch,
 'signature',encode(app_private.notification_simulator_signature(target_institute_id,target_attempt_id,ref,target_callback_event_id,target_status,epoch,r.callback_key),'hex'));
end $$;
revoke all on function app_private.build_simulated_notification_callback(uuid,uuid,uuid,text) from public,anon,authenticated;

create function app_private.guard_notification_simulator_callback() returns trigger
language plpgsql security invoker set search_path='' as $$
declare o app_private.notification_dispatch_outcomes%rowtype; terminal text; now_epoch bigint;
begin
 -- Preserve provider evidence after suspension; do not create new attempts.
 perform 1 from public.institutes i where i.id=new.institute_id for update;
 select x.* into o from app_private.notification_dispatch_outcomes x where x.institute_id=new.institute_id and x.attempt_id=new.attempt_id and x.outcome='ACCEPTED';
 new.received_at:=clock_timestamp(); now_epoch:=floor(extract(epoch from new.received_at))::bigint;
 if o.attempt_id is null or new.provider_reference is distinct from o.provider_reference
 or new.event_epoch<floor(extract(epoch from o.recorded_at))::bigint
 or new.event_epoch<now_epoch-300 or new.event_epoch>now_epoch+30
 or not exists(select 1 from app_private.notification_simulator_runs r where r.institute_id=new.institute_id and r.attempt_id=new.attempt_id and r.scenario='ACCEPTED') then
 raise exception 'Callback source or timestamp invalid' using errcode='23514',detail='NOTIFICATION_CALLBACK_STATE'; end if;
 select x.reported_status into terminal from app_private.notification_simulator_callbacks x where x.institute_id=new.institute_id and x.attempt_id=new.attempt_id and x.disposition='APPLIED';
 new.disposition:=case when terminal is not null and terminal<>new.reported_status then 'IGNORED_TERMINAL'
 when terminal is not null or new.reported_status='SENT' then 'NO_CHANGE' else 'APPLIED' end;
 return new;
end $$;
revoke all on function app_private.guard_notification_simulator_callback() from public,anon,authenticated;
create trigger guard_notification_simulator_callback before insert on app_private.notification_simulator_callbacks for each row execute function app_private.guard_notification_simulator_callback();

-- Authenticate before replay lookup, then exact signed-event deduplication.
-- Distinct valid callbacks after the first terminal result are recorded but
-- cannot regress delivery state or authorize another attempt.
create function app_private.process_simulated_notification_callback(target_institute_id uuid,target_attempt_id uuid,target_provider_reference text,target_callback_event_id uuid,target_status text,target_event_epoch bigint,target_signature text)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare r app_private.notification_simulator_runs%rowtype; o app_private.notification_dispatch_outcomes%rowtype;
 c app_private.notification_simulator_callbacks%rowtype; expected bytea; supplied bytea; mismatch integer:=0; idx integer; now_epoch bigint; created boolean:=false;
begin
 if target_institute_id is null or target_attempt_id is null or target_callback_event_id is null or target_status is null
 or target_status not in ('SENT','DELIVERED','FAILED') or target_provider_reference is null or target_provider_reference !~ '^SIM-[0-9A-F]{32}$'
 or target_event_epoch is null or target_event_epoch not between 946684800 and 4102444800
 or target_signature is null or target_signature !~ '^[0-9a-f]{64}$' then
 raise exception 'Invalid synthetic callback' using errcode='22023',detail='INVALID_NOTIFICATION_CALLBACK'; end if;
 perform 1 from public.institutes i where i.id=target_institute_id for update;
 select x.* into r from app_private.notification_simulator_runs x where x.institute_id=target_institute_id and x.attempt_id=target_attempt_id and x.scenario='ACCEPTED';
 select x.* into o from app_private.notification_dispatch_outcomes x where x.institute_id=target_institute_id and x.attempt_id=target_attempt_id and x.outcome='ACCEPTED';
 if r.callback_key is null or o.provider_reference is distinct from target_provider_reference then
 raise exception 'Callback authentication failed' using errcode='42501',detail='NOTIFICATION_CALLBACK_UNAUTHENTICATED'; end if;
 expected:=app_private.notification_simulator_signature(target_institute_id,target_attempt_id,target_provider_reference,target_callback_event_id,target_status,target_event_epoch,r.callback_key);
 supplied:=decode(target_signature,'hex');
 -- Fixed 32-byte comparison without an early exit.
 for idx in 0..31 loop mismatch:=mismatch | (get_byte(expected,idx) # get_byte(supplied,idx)); end loop;
 if mismatch<>0 then raise exception 'Callback authentication failed' using errcode='42501',detail='NOTIFICATION_CALLBACK_UNAUTHENTICATED'; end if;
 select x.* into c from app_private.notification_simulator_callbacks x where x.institute_id=target_institute_id and x.callback_event_id=target_callback_event_id;
 if found then
  if c.attempt_id is distinct from target_attempt_id or c.provider_reference is distinct from target_provider_reference
  or c.reported_status is distinct from target_status or c.event_epoch is distinct from target_event_epoch then
  raise exception 'Callback event conflict' using errcode='22023',detail='NOTIFICATION_CALLBACK_CONFLICT'; end if;
 else
  now_epoch:=floor(extract(epoch from clock_timestamp()))::bigint;
  if target_event_epoch<now_epoch-300 or target_event_epoch>now_epoch+30 or target_event_epoch<floor(extract(epoch from o.recorded_at))::bigint then
  raise exception 'Callback outside accepted time window' using errcode='22023',detail='NOTIFICATION_CALLBACK_EXPIRED'; end if;
  insert into app_private.notification_simulator_callbacks(institute_id,attempt_id,callback_event_id,provider_reference,reported_status,event_epoch,disposition)
  values(target_institute_id,target_attempt_id,target_callback_event_id,target_provider_reference,target_status,target_event_epoch,'NO_CHANGE') returning * into c;
  created:=true;
 end if;
 return jsonb_build_object('status',case when created then 'RECORDED' else 'EXISTING' end,'created',created,
 'callback_id',c.id,'callback_event_id',c.callback_event_id,'attempt_id',c.attempt_id,'reported_status',c.reported_status,
 'disposition',c.disposition,'received_at',c.received_at,'dispatch_mode','SIMULATION','external_delivery_allowed',false);
end $$;
revoke all on function app_private.process_simulated_notification_callback(uuid,uuid,text,uuid,text,bigint,text) from public,anon,authenticated;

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
left join app_private.notification_dispatch_outcomes o on o.institute_id=a.institute_id and o.attempt_id=a.id
left join app_private.notification_manual_resends m on m.institute_id=d.institute_id and m.delivery_id=d.id
left join app_private.notification_simulator_runs sim on sim.institute_id=a.institute_id and sim.attempt_id=a.id
left join lateral (select x.id,x.reported_status,x.received_at from app_private.notification_simulator_callbacks x
 where x.institute_id=a.institute_id and x.attempt_id=a.id and x.disposition='APPLIED' order by x.received_at,x.id limit 1) cb on true;
revoke all on app_private.notification_delivery_state from public,anon,authenticated;


