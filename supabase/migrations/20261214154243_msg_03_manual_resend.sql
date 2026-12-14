-- MSG-03.3: explicit one-shot manual resend authorization, same immutable delivery.
-- No external delivery, no new source event, no recipient substitution.
alter table app_private.notification_dispatch_attempts drop constraint notification_dispatch_attempts_attempt_number_check;
alter table app_private.notification_dispatch_attempts add constraint notification_dispatch_attempts_attempt_number_check check(attempt_number between 1 and 4);
create table app_private.notification_manual_resends (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null,
 delivery_id uuid not null,
 previous_attempt_id uuid not null,
 requested_by_membership_id uuid not null,
 request_id uuid not null,
 reason text not null check(length(reason) between 5 and 240 and reason=btrim(reason) and reason !~ '[[:cntrl:]]'),
 requested_at timestamptz not null default clock_timestamp() check(isfinite(requested_at)),
 unique(institute_id,id),
 unique(institute_id,delivery_id),
 unique(institute_id,request_id),
 foreign key(institute_id,delivery_id) references app_private.notification_deliveries(institute_id,id) on delete restrict,
 foreign key(institute_id,previous_attempt_id) references app_private.notification_dispatch_attempts(institute_id,id) on delete restrict,
 foreign key(institute_id,requested_by_membership_id) references public.institute_memberships(institute_id,id) on delete restrict
);
alter table app_private.notification_manual_resends enable row level security;
revoke all on app_private.notification_manual_resends from public,anon,authenticated;
create trigger reject_notification_manual_resend_change before update or delete on app_private.notification_manual_resends for each row execute function app_private.reject_notification_evidence_change();
create trigger reject_notification_manual_resend_truncate before truncate on app_private.notification_manual_resends for each statement execute function app_private.reject_notification_evidence_change();

-- Return a non-writing eligibility reason; only confirmed terminal provider
-- non-acceptance is eligible. Missing contact/render failures need separate
-- remediation, not automatic rerouting. One extra attempt, no retry reset.
create function app_private.notification_manual_resend_failure(i uuid,did uuid,expected_attempt uuid)
returns text language plpgsql volatile security invoker set search_path='' as $$
declare a app_private.notification_dispatch_attempts%rowtype; o app_private.notification_dispatch_outcomes%rowtype; q app_private.notification_queue_events%rowtype; d app_private.notification_deliveries%rowtype; invalid text;
begin
 select x.* into d from app_private.notification_deliveries x where x.institute_id=i and x.id=did;
 if d.id is null then return 'NOTIFICATION_NOT_FOUND'; end if;
 if exists(select 1 from app_private.notification_manual_resends m where m.institute_id=i and m.delivery_id=did) then return 'MANUAL_RESEND_LIMIT_REACHED'; end if;
 select x.* into a from app_private.notification_dispatch_attempts x where x.institute_id=i and x.delivery_id=did order by x.attempt_number desc limit 1;
 if a.id is null then return 'NOT_ELIGIBLE'; end if;
 if a.id is distinct from expected_attempt then return 'ATTEMPT_CHANGED'; end if;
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

create function app_private.guard_notification_manual_resend() returns trigger
language plpgsql security invoker set search_path='' as $$
declare actor uuid; invalid text;
begin
 actor:=app_private.lock_people_actor(new.institute_id,'NOTIFICATION_MANAGE');
 if actor is distinct from new.requested_by_membership_id then raise exception 'Manual resend actor mismatch' using errcode='42501'; end if;
 invalid:=app_private.notification_manual_resend_failure(new.institute_id,new.delivery_id,new.previous_attempt_id);
 if invalid is not null then raise exception 'Manual resend not eligible' using errcode='23514',detail=invalid; end if;
 new.requested_at:=clock_timestamp();
 return new;
end $$;
revoke all on function app_private.guard_notification_manual_resend() from public,anon,authenticated;
create trigger guard_notification_manual_resend before insert on app_private.notification_manual_resends for each row execute function app_private.guard_notification_manual_resend();

create or replace function app_private.notification_dispatch_eligible(i uuid,did uuid)
returns boolean language sql volatile security invoker set search_path='' as $$
 select coalesce((select
 (m.id is null and a.attempt_number<3 and o.outcome='REJECTED_RETRYABLE' and o.retry_at is not null and o.retry_at<=clock_timestamp())
 or (m.previous_attempt_id=a.id and a.attempt_number<4 and (o.outcome='REJECTED_FINAL' or (o.outcome='REJECTED_RETRYABLE' and o.retry_at is null and a.attempt_number=3)))
 from app_private.notification_dispatch_attempts a left join app_private.notification_dispatch_outcomes o on o.institute_id=a.institute_id and o.attempt_id=a.id
 left join app_private.notification_manual_resends m on m.institute_id=a.institute_id and m.delivery_id=a.delivery_id
 where a.institute_id=i and a.delivery_id=did order by a.attempt_number desc limit 1),false)
 or not exists(select 1 from app_private.notification_dispatch_attempts a where a.institute_id=i and a.delivery_id=did)
$$;
revoke all on function app_private.notification_dispatch_eligible(uuid,uuid) from public,anon,authenticated;

create or replace function app_private.guard_notification_dispatch_attempt() returns trigger
language plpgsql security invoker set search_path='' as $$
declare q app_private.notification_queue_events%rowtype; n integer;
begin
 perform 1 from public.institutes i where i.id=new.institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 select x.* into q from app_private.notification_queue_events x where x.institute_id=new.institute_id and x.delivery_id=new.delivery_id order by x.version desc limit 1;
 select coalesce(max(a.attempt_number),0) into n from app_private.notification_dispatch_attempts a where a.institute_id=new.institute_id and a.delivery_id=new.delivery_id;
 new.started_at:=clock_timestamp(); new.outcome_deadline:=new.started_at+interval '2 minutes';
 if q.id is distinct from new.reservation_id or q.action is distinct from 'RESERVED' or q.lease_until<=new.started_at
 or new.attempt_number<>n+1 or n>=4 or not app_private.notification_dispatch_eligible(new.institute_id,new.delivery_id)
 or app_private.notification_reservation_failure(new.institute_id,new.delivery_id) is not null then
 raise exception 'Invalid dispatch boundary' using errcode='23514',detail='NOTIFICATION_DISPATCH_FENCED'; end if;
 return new;
end $$;
revoke all on function app_private.guard_notification_dispatch_attempt() from public,anon,authenticated;

create or replace function app_private.guard_notification_dispatch_outcome() returns trigger
language plpgsql security invoker set search_path='' as $$
declare a app_private.notification_dispatch_attempts%rowtype;
begin
 -- Preserve outcome evidence even if the institute was suspended after start.
 perform 1 from public.institutes i where i.id=new.institute_id for update;
 select x.* into a from app_private.notification_dispatch_attempts x where x.institute_id=new.institute_id and x.id=new.attempt_id;
 if a.id is null then raise exception 'Attempt not found' using errcode='23514',detail='NOTIFICATION_DISPATCH_FENCED'; end if;
 new.recorded_at:=clock_timestamp();
 new.retry_at:=case when new.outcome='REJECTED_RETRYABLE' and a.attempt_number<3 and not exists(select 1 from app_private.notification_manual_resends m where m.institute_id=a.institute_id and m.delivery_id=a.delivery_id) then new.recorded_at+case when a.attempt_number=1 then interval '1 minute' else interval '5 minutes' end end;
 new.failure_code:=case new.outcome when 'REJECTED_RETRYABLE' then 'PROVIDER_REJECTED_TEMPORARY' when 'REJECTED_FINAL' then 'PROVIDER_REJECTED_PERMANENT' when 'UNKNOWN' then 'OUTCOME_UNCERTAIN' end;
 new.provider_reference:=case when new.outcome='ACCEPTED' then 'SIM-'||upper(replace(a.id::text,'-','')) end;
 return new;
end $$;
revoke all on function app_private.guard_notification_dispatch_outcome() from public,anon,authenticated;

create function app_private.request_notification_resend(target_institute_id uuid,target_delivery_id uuid,expected_attempt_id uuid,request_id uuid,resend_reason text)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; m app_private.notification_manual_resends%rowtype; normalized text; invalid text; created boolean:=false;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'NOTIFICATION_MANAGE');
 normalized:=btrim(resend_reason);
 if target_delivery_id is null or expected_attempt_id is null or request_id is null or normalized is null or length(normalized) not between 5 and 240 or resend_reason ~ '[[:cntrl:]]' then raise exception 'Invalid resend request' using errcode='22023',detail='INVALID_NOTIFICATION_RESEND'; end if;
 select x.* into m from app_private.notification_manual_resends x where x.institute_id=target_institute_id and x.request_id=request_notification_resend.request_id;
 if found then
 if m.delivery_id is distinct from target_delivery_id or m.previous_attempt_id is distinct from expected_attempt_id or m.requested_by_membership_id is distinct from actor or m.reason is distinct from normalized then
 raise exception 'Resend request conflict' using errcode='22023',detail='NOTIFICATION_RESEND_CONFLICT'; end if;
 else
 invalid:=app_private.notification_manual_resend_failure(target_institute_id,target_delivery_id,expected_attempt_id);
 if invalid is not null then return jsonb_build_object('status',invalid,'created',false,'external_delivery_allowed',false); end if;
 insert into app_private.notification_manual_resends(institute_id,delivery_id,previous_attempt_id,requested_by_membership_id,request_id,reason)
 values(target_institute_id,target_delivery_id,expected_attempt_id,actor,request_id,normalized) returning * into m;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,reason,before_data,after_data)
 values(target_institute_id,actor,'REQUEST_NOTIFICATION_RESEND','notification_delivery',target_delivery_id,normalized,
 jsonb_build_object('previous_attempt_id',expected_attempt_id,'delivery_status','FAILED'),
 jsonb_build_object('resend_id',m.id,'previous_attempt_id',expected_attempt_id,'requested_at',m.requested_at,'delivery_status','QUEUED'));
 created:=true;
 end if;
 return jsonb_build_object('status',case when created then 'RESEND_QUEUED' else 'EXISTING' end,'created',created,'resend_id',m.id,'delivery_id',m.delivery_id,'previous_attempt_id',m.previous_attempt_id,'requested_at',m.requested_at,'requested_by_membership_id',m.requested_by_membership_id,'external_delivery_allowed',false);
end $$;
revoke all on function app_private.request_notification_resend(uuid,uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function app_private.request_notification_resend(uuid,uuid,uuid,uuid,text) to authenticated;
create function public.request_notification_resend(target_institute_id uuid,target_delivery_id uuid,expected_attempt_id uuid,request_id uuid,resend_reason text)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.request_notification_resend(target_institute_id,target_delivery_id,expected_attempt_id,request_id,resend_reason)
$$;
revoke all on function public.request_notification_resend(uuid,uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.request_notification_resend(uuid,uuid,uuid,uuid,text) to authenticated;

create or replace view app_private.notification_delivery_state with (security_invoker=true) as
select d.institute_id,d.id as delivery_id,
 case when q.action='BLOCKED' then 'FAILED'
 when m.id is not null and m.previous_attempt_id=a.id then 'QUEUED'
 when o.outcome='ACCEPTED' then 'SENT'
 when o.outcome in ('REJECTED_FINAL','UNKNOWN') or (o.outcome='REJECTED_RETRYABLE' and o.retry_at is null)
 or (a.id is not null and o.attempt_id is null and a.outcome_deadline<=statement_timestamp()) then 'FAILED'
 else d.initial_status end as delivery_status,
 case when q.action='BLOCKED' then q.failure_code
 when m.id is not null and m.previous_attempt_id=a.id then null
 when o.outcome='REJECTED_RETRYABLE' and o.retry_at is null then 'RETRY_LIMIT_REACHED'
 when o.failure_code is not null then o.failure_code
 when a.id is not null and o.attempt_id is null and a.outcome_deadline<=statement_timestamp() then 'OUTCOME_UNCERTAIN'
 else d.initial_failure_code end as failure_code,
 coalesce(a.attempt_number,d.initial_attempt_count) as attempt_count,
 coalesce(o.provider_reference,d.initial_provider_reference) as provider_reference,
 case when q.action='BLOCKED' then q.recorded_at
 when m.id is not null and m.previous_attempt_id=a.id then m.requested_at
 when o.attempt_id is not null then o.recorded_at
 when a.id is not null and a.outcome_deadline<=statement_timestamp() then a.outcome_deadline
 else coalesce(a.started_at,d.captured_at) end as status_at
from app_private.notification_deliveries d
left join lateral (select x.action,x.failure_code,x.recorded_at from app_private.notification_queue_events x where x.institute_id=d.institute_id and x.delivery_id=d.id order by x.version desc limit 1) q on true
left join lateral (select x.* from app_private.notification_dispatch_attempts x where x.institute_id=d.institute_id and x.delivery_id=d.id order by x.attempt_number desc limit 1) a on true
left join app_private.notification_dispatch_outcomes o on o.institute_id=a.institute_id and o.attempt_id=a.id
left join app_private.notification_manual_resends m on m.institute_id=d.institute_id and m.delivery_id=d.id;
revoke all on app_private.notification_delivery_state from public,anon,authenticated;

-- Add safe resend context to detail, not contact data or request key.
create or replace function app_private.get_notification_details(target_institute_id uuid,target_delivery_id uuid)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare result jsonb; latest_attempt uuid; m app_private.notification_manual_resends%rowtype; invalid text;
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
 select a.id into latest_attempt from app_private.notification_dispatch_attempts a where a.institute_id=target_institute_id and a.delivery_id=target_delivery_id order by a.attempt_number desc limit 1;
 select x.* into m from app_private.notification_manual_resends x where x.institute_id=target_institute_id and x.delivery_id=target_delivery_id;
 invalid:=app_private.notification_manual_resend_failure(target_institute_id,target_delivery_id,latest_attempt);
 return result||jsonb_build_object('latest_attempt_id',latest_attempt,'can_request_resend',invalid is null,'resend_block_reason',invalid,
 'manual_resend_id',m.id,'manual_resend_requested_at',m.requested_at,'manual_resend_requested_by_membership_id',m.requested_by_membership_id);
end $$;
revoke all on function app_private.get_notification_details(uuid,uuid) from public,anon,authenticated;
grant execute on function app_private.get_notification_details(uuid,uuid) to authenticated;
