-- MSG-03.2: durable attempt fence and safe retry policy.
-- SIMULATION ONLY. No payload release, network calls, worker activation or
-- provider credentials. Future adapter must commit the fence before I/O.
create table app_private.notification_dispatch_attempts (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null,
 delivery_id uuid not null,
 reservation_id uuid not null,
 attempt_number integer not null check(attempt_number between 1 and 3),
 dispatch_mode text not null default 'SIMULATION' check(dispatch_mode='SIMULATION'),
 started_at timestamptz not null default clock_timestamp() check(isfinite(started_at)),
 outcome_deadline timestamptz not null check(isfinite(outcome_deadline) and outcome_deadline>started_at),
 unique(institute_id,id),
 unique(institute_id,reservation_id),
 unique(institute_id,delivery_id,attempt_number),
 foreign key(institute_id,delivery_id) references app_private.notification_deliveries(institute_id,id) on delete restrict,
 foreign key(institute_id,reservation_id) references app_private.notification_queue_events(institute_id,id) on delete restrict
);
create table app_private.notification_dispatch_outcomes (
 attempt_id uuid primary key,
 institute_id uuid not null,
 outcome text not null check(outcome in ('ACCEPTED','REJECTED_RETRYABLE','REJECTED_FINAL','UNKNOWN')),
 failure_code text,
 provider_reference text unique,
 retry_at timestamptz check(isfinite(retry_at)),
 recorded_at timestamptz not null default clock_timestamp() check(isfinite(recorded_at)),
 foreign key(institute_id,attempt_id) references app_private.notification_dispatch_attempts(institute_id,id) on delete restrict,
 check((outcome='ACCEPTED' and failure_code is null and retry_at is null and provider_reference is not null and provider_reference='SIM-'||upper(replace(attempt_id::text,'-','')))
 or (outcome='REJECTED_RETRYABLE' and failure_code is not null and failure_code='PROVIDER_REJECTED_TEMPORARY' and provider_reference is null)
 or (outcome='REJECTED_FINAL' and failure_code is not null and failure_code='PROVIDER_REJECTED_PERMANENT' and provider_reference is null and retry_at is null)
 or (outcome='UNKNOWN' and failure_code is not null and failure_code='OUTCOME_UNCERTAIN' and provider_reference is null and retry_at is null)),
 check(retry_at is null or retry_at>recorded_at)
);
alter table app_private.notification_dispatch_attempts enable row level security;
alter table app_private.notification_dispatch_outcomes enable row level security;
revoke all on app_private.notification_dispatch_attempts,app_private.notification_dispatch_outcomes from public,anon,authenticated;
create trigger reject_notification_attempt_change before update or delete on app_private.notification_dispatch_attempts for each row execute function app_private.reject_notification_evidence_change();
create trigger reject_notification_attempt_truncate before truncate on app_private.notification_dispatch_attempts for each statement execute function app_private.reject_notification_evidence_change();
create trigger reject_notification_outcome_change before update or delete on app_private.notification_dispatch_outcomes for each row execute function app_private.reject_notification_evidence_change();
create trigger reject_notification_outcome_truncate before truncate on app_private.notification_dispatch_outcomes for each statement execute function app_private.reject_notification_evidence_change();

-- Only a definitive, retryable non-acceptance may allow a new attempt.
-- Neither missing outcome nor UNKNOWN is a retryable rejection.
create function app_private.notification_dispatch_eligible(i uuid,did uuid)
returns boolean language sql volatile security invoker set search_path='' as $$
 select coalesce((select a.attempt_number<3 and o.outcome='REJECTED_RETRYABLE' and o.retry_at is not null and o.retry_at<=clock_timestamp()
 from app_private.notification_dispatch_attempts a left join app_private.notification_dispatch_outcomes o on o.institute_id=a.institute_id and o.attempt_id=a.id
 where a.institute_id=i and a.delivery_id=did order by a.attempt_number desc limit 1),false)
 or not exists(select 1 from app_private.notification_dispatch_attempts a where a.institute_id=i and a.delivery_id=did)
$$;
revoke all on function app_private.notification_dispatch_eligible(uuid,uuid) from public,anon,authenticated;

-- Fence existing reservation path as well as the new begin operation.
create function app_private.guard_notification_queue_dispatch_fence() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 perform 1 from public.institutes i where i.id=new.institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 if (new.action in ('RESERVED','BLOCKED') and not app_private.notification_dispatch_eligible(new.institute_id,new.delivery_id))
 or (new.action='RELEASED' and exists(select 1 from app_private.notification_dispatch_attempts a where a.institute_id=new.institute_id and a.reservation_id=new.reservation_id)) then
 raise exception 'Dispatch fence prevents queue transition' using errcode='23514',detail='NOTIFICATION_DISPATCH_FENCED'; end if;
 return new;
end $$;
revoke all on function app_private.guard_notification_queue_dispatch_fence() from public,anon,authenticated;
create trigger guard_notification_queue_dispatch_fence before insert on app_private.notification_queue_events for each row execute function app_private.guard_notification_queue_dispatch_fence();

create function app_private.guard_notification_dispatch_attempt() returns trigger
language plpgsql security invoker set search_path='' as $$
declare q app_private.notification_queue_events%rowtype; n integer;
begin
 perform 1 from public.institutes i where i.id=new.institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 select x.* into q from app_private.notification_queue_events x where x.institute_id=new.institute_id and x.delivery_id=new.delivery_id order by x.version desc limit 1;
 select coalesce(max(a.attempt_number),0) into n from app_private.notification_dispatch_attempts a where a.institute_id=new.institute_id and a.delivery_id=new.delivery_id;
 new.started_at:=clock_timestamp(); new.outcome_deadline:=new.started_at+interval '2 minutes';
 if q.id is distinct from new.reservation_id or q.action is distinct from 'RESERVED' or q.lease_until<=new.started_at
 or new.attempt_number<>n+1 or n>=3 or not app_private.notification_dispatch_eligible(new.institute_id,new.delivery_id)
 or app_private.notification_reservation_failure(new.institute_id,new.delivery_id) is not null then
 raise exception 'Invalid dispatch boundary' using errcode='23514',detail='NOTIFICATION_DISPATCH_FENCED'; end if;
 return new;
end $$;
revoke all on function app_private.guard_notification_dispatch_attempt() from public,anon,authenticated;
create trigger guard_notification_dispatch_attempt before insert on app_private.notification_dispatch_attempts for each row execute function app_private.guard_notification_dispatch_attempt();

create function app_private.guard_notification_dispatch_outcome() returns trigger
language plpgsql security invoker set search_path='' as $$
declare a app_private.notification_dispatch_attempts%rowtype;
begin
 -- Preserve outcome evidence even if the institute was suspended after start.
 perform 1 from public.institutes i where i.id=new.institute_id for update;
 select x.* into a from app_private.notification_dispatch_attempts x where x.institute_id=new.institute_id and x.id=new.attempt_id;
 if a.id is null then raise exception 'Attempt not found' using errcode='23514',detail='NOTIFICATION_DISPATCH_FENCED'; end if;
 new.recorded_at:=clock_timestamp();
 new.retry_at:=case when new.outcome='REJECTED_RETRYABLE' and a.attempt_number<3 then new.recorded_at+case when a.attempt_number=1 then interval '1 minute' else interval '5 minutes' end end;
 new.failure_code:=case new.outcome when 'REJECTED_RETRYABLE' then 'PROVIDER_REJECTED_TEMPORARY' when 'REJECTED_FINAL' then 'PROVIDER_REJECTED_PERMANENT' when 'UNKNOWN' then 'OUTCOME_UNCERTAIN' end;
 new.provider_reference:=case when new.outcome='ACCEPTED' then 'SIM-'||upper(replace(a.id::text,'-','')) end;
 return new;
end $$;
revoke all on function app_private.guard_notification_dispatch_outcome() from public,anon,authenticated;
create trigger guard_notification_dispatch_outcome before insert on app_private.notification_dispatch_outcomes for each row execute function app_private.guard_notification_dispatch_outcome();

create or replace function app_private.reserve_notification_delivery(target_institute_id uuid,request_id uuid,target_delivery_id uuid default null)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare q app_private.notification_queue_events%rowtype; prior app_private.notification_queue_events%rowtype;
 did uuid; invalid text; current_id uuid; usable boolean; created boolean:=false;
begin
 if request_id is null or target_institute_id is null then raise exception 'Invalid notification reservation' using errcode='22023',detail='INVALID_NOTIFICATION_RESERVATION'; end if;
 perform 1 from public.institutes i where i.id=target_institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 select x.* into q from app_private.notification_queue_events x where x.institute_id=target_institute_id and x.request_id=reserve_notification_delivery.request_id;
 if found then
 if q.requested_delivery_id is distinct from target_delivery_id then raise exception 'Reservation request conflict' using errcode='22023',detail='NOTIFICATION_RESERVATION_CONFLICT'; end if;
 else
 -- Per-institute lock serializes candidate selection with capture, permission
 -- changes and other workers. No cross-tenant global worker lock.
 select d.id into did from app_private.notification_deliveries d
 left join lateral (select x.action,x.lease_until from app_private.notification_queue_events x
 where x.institute_id=d.institute_id and x.delivery_id=d.id order by x.version desc limit 1) l on true
 where d.institute_id=target_institute_id and d.initial_status='QUEUED'
 and (target_delivery_id is null or d.id=target_delivery_id)
 and app_private.notification_dispatch_eligible(d.institute_id,d.id)
 and (l.action is null or l.action='RELEASED' or (l.action='RESERVED' and l.lease_until<=clock_timestamp()))
 order by d.captured_at,d.id limit 1;
 if did is null then return jsonb_build_object('status','NO_WORK','created',false,'usable',false,'delivery_activation','NOT_CONFIGURED'); end if;
 select x.* into prior from app_private.notification_queue_events x where x.institute_id=target_institute_id and x.delivery_id=did order by x.version desc limit 1;
 invalid:=app_private.notification_reservation_failure(target_institute_id,did);
 insert into app_private.notification_queue_events(institute_id,delivery_id,version,action,request_id,requested_delivery_id,lease_until,failure_code)
 values(target_institute_id,did,coalesce(prior.version,0)+1,case when invalid is null then 'RESERVED' else 'BLOCKED' end,
 request_id,target_delivery_id,case when invalid is null then clock_timestamp()+interval '2 minutes' end,invalid) returning * into q;
 created:=true;
 end if;
 select x.id into current_id from app_private.notification_queue_events x where x.institute_id=target_institute_id and x.delivery_id=q.delivery_id order by x.version desc limit 1;
 usable:=q.action='RESERVED' and q.id=current_id and q.lease_until>clock_timestamp();
 if usable then usable:=not exists(select 1 from app_private.notification_dispatch_attempts a where a.institute_id=target_institute_id and a.reservation_id=q.id) and app_private.notification_dispatch_eligible(target_institute_id,q.delivery_id) and app_private.notification_reservation_failure(target_institute_id,q.delivery_id) is null; end if;
 return jsonb_build_object('status',q.action,'created',created,'usable',usable,'delivery_id',q.delivery_id,'queue_event_id',q.id,
 'reservation_id',case when q.action='RESERVED' then q.id end,'lease_until',q.lease_until,'failure_code',q.failure_code,
 'delivery_activation','NOT_CONFIGURED');
end $$;
revoke all on function app_private.reserve_notification_delivery(uuid,uuid,uuid) from public,anon,authenticated;


create or replace function app_private.release_notification_reservation(target_institute_id uuid,target_reservation_id uuid)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare original app_private.notification_queue_events%rowtype; prior app_private.notification_queue_events%rowtype; saved app_private.notification_queue_events%rowtype;
begin
 perform 1 from public.institutes i where i.id=target_institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 select x.* into original from app_private.notification_queue_events x where x.institute_id=target_institute_id and x.id=target_reservation_id and x.action='RESERVED';
 if not found then return jsonb_build_object('status','RESERVATION_NOT_FOUND','created',false); end if;
 select x.* into saved from app_private.notification_queue_events x where x.institute_id=target_institute_id and x.reservation_id=original.id and x.action='RELEASED';
 if found then return jsonb_build_object('status','RELEASED','created',false,'queue_event_id',saved.id,'delivery_id',saved.delivery_id); end if;
 select x.* into prior from app_private.notification_queue_events x where x.institute_id=target_institute_id and x.delivery_id=original.delivery_id order by x.version desc limit 1;
 if exists(select 1 from app_private.notification_dispatch_attempts a where a.institute_id=target_institute_id and a.reservation_id=original.id) then return jsonb_build_object('status','DISPATCH_STARTED','created',false); end if;
 if prior.id is distinct from original.id or original.lease_until<=clock_timestamp() then return jsonb_build_object('status','STALE_RESERVATION','created',false); end if;
 insert into app_private.notification_queue_events(institute_id,delivery_id,version,action,reservation_id)
 values(target_institute_id,original.delivery_id,prior.version+1,'RELEASED',original.id) returning * into saved;
 return jsonb_build_object('status','RELEASED','created',true,'queue_event_id',saved.id,'delivery_id',saved.delivery_id);
end $$;
revoke all on function app_private.release_notification_reservation(uuid,uuid) from public,anon,authenticated;


-- Exact reservation ID is the idempotency key. Existing attempts never
-- return a fresh dispatch authorization, including on transport retries.
create function app_private.begin_notification_dispatch(target_institute_id uuid,target_reservation_id uuid)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare q app_private.notification_queue_events%rowtype; a app_private.notification_dispatch_attempts%rowtype; latest_id uuid; n integer; invalid text; rel jsonb; blocked jsonb;
begin
 if target_reservation_id is null then raise exception 'Reservation required' using errcode='22023'; end if;
 perform 1 from public.institutes i where i.id=target_institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 select x.* into a from app_private.notification_dispatch_attempts x where x.institute_id=target_institute_id and x.reservation_id=target_reservation_id;
 if found then return jsonb_build_object('status','EXISTING','created',false,'attempt_id',a.id,'attempt_number',a.attempt_number,'dispatch_mode',a.dispatch_mode,'may_simulate',false,'external_delivery_allowed',false); end if;
 select x.* into q from app_private.notification_queue_events x where x.institute_id=target_institute_id and x.id=target_reservation_id and x.action='RESERVED';
 if not found then return jsonb_build_object('status','RESERVATION_NOT_FOUND','created',false,'may_simulate',false,'external_delivery_allowed',false); end if;
 select x.id into latest_id from app_private.notification_queue_events x where x.institute_id=target_institute_id and x.delivery_id=q.delivery_id order by x.version desc limit 1;
 if latest_id is distinct from q.id or q.lease_until<=clock_timestamp() or not app_private.notification_dispatch_eligible(target_institute_id,q.delivery_id) then
 return jsonb_build_object('status','STALE_RESERVATION','created',false,'may_simulate',false,'external_delivery_allowed',false); end if;
 invalid:=app_private.notification_reservation_failure(target_institute_id,q.delivery_id);
 if invalid is not null then
 rel:=app_private.release_notification_reservation(target_institute_id,q.id);
 if rel->>'status'<>'RELEASED' then return jsonb_build_object('status','STALE_RESERVATION','created',false,'may_simulate',false,'external_delivery_allowed',false); end if;
 blocked:=app_private.reserve_notification_delivery(target_institute_id,gen_random_uuid(),q.delivery_id);
 return blocked||jsonb_build_object('may_simulate',false,'external_delivery_allowed',false);
 end if;
 select coalesce(max(x.attempt_number),0)+1 into n from app_private.notification_dispatch_attempts x where x.institute_id=target_institute_id and x.delivery_id=q.delivery_id;
 insert into app_private.notification_dispatch_attempts(institute_id,delivery_id,reservation_id,attempt_number,outcome_deadline)
 values(target_institute_id,q.delivery_id,q.id,n,clock_timestamp()+interval '2 minutes') returning * into a;
 return jsonb_build_object('status','STARTED','created',true,'attempt_id',a.id,'attempt_number',a.attempt_number,'dispatch_mode',a.dispatch_mode,
 'outcome_deadline',a.outcome_deadline,'may_simulate',true,'external_delivery_allowed',false);
end $$;
revoke all on function app_private.begin_notification_dispatch(uuid,uuid) from public,anon,authenticated;

-- Trusted internal simulation outcome only. Never infer rejection from a
-- timeout. An unresolved/UNKNOWN attempt is fenced until explicit future
-- reconciliation; no manual resend of uncertain attempts in this slice.
create function app_private.record_notification_simulation_outcome(target_institute_id uuid,target_attempt_id uuid,target_outcome text)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare a app_private.notification_dispatch_attempts%rowtype; o app_private.notification_dispatch_outcomes%rowtype; created boolean:=false;
begin
 if target_outcome is null or target_outcome not in ('ACCEPTED','REJECTED_RETRYABLE','REJECTED_FINAL','UNKNOWN') then raise exception 'Invalid outcome' using errcode='22023',detail='INVALID_NOTIFICATION_OUTCOME'; end if;
 perform 1 from public.institutes i where i.id=target_institute_id for update;
 select x.* into a from app_private.notification_dispatch_attempts x where x.institute_id=target_institute_id and x.id=target_attempt_id;
 if not found then return jsonb_build_object('status','ATTEMPT_NOT_FOUND','created',false); end if;
 select x.* into o from app_private.notification_dispatch_outcomes x where x.institute_id=target_institute_id and x.attempt_id=a.id;
 if found then
 if o.outcome is distinct from target_outcome then raise exception 'Outcome conflict' using errcode='22023',detail='NOTIFICATION_OUTCOME_CONFLICT'; end if;
 else
 insert into app_private.notification_dispatch_outcomes(attempt_id,institute_id,outcome) values(a.id,target_institute_id,target_outcome) returning * into o;
 created:=true;
 end if;
 return jsonb_build_object('status','RECORDED','created',created,'attempt_id',a.id,'attempt_number',a.attempt_number,'outcome',o.outcome,
 'failure_code',o.failure_code,'provider_reference',o.provider_reference,'retry_at',o.retry_at,'dispatch_mode','SIMULATION','external_delivery_allowed',false);
end $$;
revoke all on function app_private.record_notification_simulation_outcome(uuid,uuid,text) from public,anon,authenticated;

-- Pending attempts retain QUEUED until deadline. Unresolved expiry is a
-- derived FAILED/OUTCOME_UNCERTAIN, never a reason for another dispatch.
create or replace view app_private.notification_delivery_state with (security_invoker=true) as
select d.institute_id,d.id as delivery_id,
 case when q.action='BLOCKED' then 'FAILED'
 when o.outcome='ACCEPTED' then 'SENT'
 when o.outcome in ('REJECTED_FINAL','UNKNOWN') or (o.outcome='REJECTED_RETRYABLE' and o.retry_at is null)
 or (a.id is not null and o.attempt_id is null and a.outcome_deadline<=statement_timestamp()) then 'FAILED'
 else d.initial_status end as delivery_status,
 case when q.action='BLOCKED' then q.failure_code
 when o.outcome='REJECTED_RETRYABLE' and o.retry_at is null then 'RETRY_LIMIT_REACHED'
 when o.failure_code is not null then o.failure_code
 when a.id is not null and o.attempt_id is null and a.outcome_deadline<=statement_timestamp() then 'OUTCOME_UNCERTAIN'
 else d.initial_failure_code end as failure_code,
 coalesce(a.attempt_number,d.initial_attempt_count) as attempt_count,
 coalesce(o.provider_reference,d.initial_provider_reference) as provider_reference,
 case when q.action='BLOCKED' then q.recorded_at
 when o.attempt_id is not null then o.recorded_at
 when a.id is not null and a.outcome_deadline<=statement_timestamp() then a.outcome_deadline
 else coalesce(a.started_at,d.captured_at) end as status_at
from app_private.notification_deliveries d
left join lateral (select x.action,x.failure_code,x.recorded_at from app_private.notification_queue_events x where x.institute_id=d.institute_id and x.delivery_id=d.id order by x.version desc limit 1) q on true
left join lateral (select x.* from app_private.notification_dispatch_attempts x where x.institute_id=d.institute_id and x.delivery_id=d.id order by x.attempt_number desc limit 1) a on true
left join app_private.notification_dispatch_outcomes o on o.institute_id=a.institute_id and o.attempt_id=a.id;
revoke all on app_private.notification_delivery_state from public,anon,authenticated;
