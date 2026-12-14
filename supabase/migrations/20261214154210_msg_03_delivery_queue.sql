-- MSG-03.1: durable pre-dispatch reservations, immutable history.
-- This slice cannot submit to a provider. Expired reservations are safe to
-- reclaim ONLY because no dispatch operation or payload release exists.
create table app_private.notification_queue_events (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null,
 delivery_id uuid not null,
 version integer not null check(version>0),
 action text not null check(action in ('RESERVED','RELEASED','BLOCKED')),
 request_id uuid,
 requested_delivery_id uuid,
 reservation_id uuid,
 lease_until timestamptz,
 failure_code text check(failure_code in ('RECIPIENT_CHANGED','PREFERENCE_CHANGED','SOURCE_CHANGED')),
 recorded_at timestamptz not null default clock_timestamp() check(isfinite(recorded_at)),
 unique(institute_id,id),
 unique(institute_id,delivery_id,version),
 unique(institute_id,request_id),
 foreign key(institute_id,delivery_id) references app_private.notification_deliveries(institute_id,id) on delete restrict,
 foreign key(institute_id,reservation_id) references app_private.notification_queue_events(institute_id,id) on delete restrict,
 check(
 (action='RESERVED' and request_id is not null and reservation_id is null and lease_until is not null and isfinite(lease_until) and lease_until>recorded_at and failure_code is null)
 or (action='RELEASED' and request_id is null and requested_delivery_id is null and reservation_id is not null and lease_until is null and failure_code is null)
 or (action='BLOCKED' and request_id is not null and reservation_id is null and lease_until is null and failure_code is not null)),
 check(requested_delivery_id is null or requested_delivery_id=delivery_id)
);
create index notification_queue_reservation_idx on app_private.notification_queue_events(institute_id,reservation_id) where reservation_id is not null;
alter table app_private.notification_queue_events enable row level security;
revoke all on app_private.notification_queue_events from public,anon,authenticated;
create trigger reject_notification_queue_change before update or delete on app_private.notification_queue_events for each row execute function app_private.reject_notification_evidence_change();
create trigger reject_notification_queue_truncate before truncate on app_private.notification_queue_events for each statement execute function app_private.reject_notification_evidence_change();

-- Revalidate exact captured recipient and source at reservation time. Never
-- substitute a different destination, message body or recipient.
create function app_private.notification_reservation_failure(i uuid,did uuid)
returns text language plpgsql volatile security invoker set search_path='' as $$
declare d app_private.notification_deliveries%rowtype; e app_private.notification_events%rowtype;
 r public.student_notification_recipients%rowtype; s public.students%rowtype; prefs jsonb;
 a app_private.attendance_records%rowtype; sess public.sessions%rowtype; h public.session_change_history%rowtype;
 latest_status text; current_session uuid; tz text;
begin
 select x.* into d from app_private.notification_deliveries x where x.institute_id=i and x.id=did;
 select x.* into e from app_private.notification_events x where x.institute_id=i and x.id=d.event_id;
 if d.id is null or d.initial_status<>'QUEUED' or e.id is null then
 raise exception 'Eligible original delivery required' using errcode='22023',detail='INVALID_NOTIFICATION_RESERVATION'; end if;
 prefs:=app_private.resolve_notification_preferences(i);
 if (e.event_type='ATTENDANCE_PRESENT' and not coalesce((prefs->>'attendance_present_enabled')::boolean,false))
 or (e.event_type='ATTENDANCE_ABSENT' and not coalesce((prefs->>'attendance_absent_enabled')::boolean,false))
 or (prefs->>'requested_sms_sender') is distinct from e.requested_sms_sender then return 'PREFERENCE_CHANGED'; end if;
 select x.* into s from public.students x where x.institute_id=i and x.id=d.student_id and x.active;
 select x.* into r from public.student_notification_recipients x where x.institute_id=i and x.student_id=d.student_id
 and x.id=d.recipient_id and x.active and x.channel=d.channel
 and x.purpose=d.recipient_snapshot->>'purpose';
 if s.id is null or r.id is null or r.destination is distinct from d.destination
 or r.permission_status not in ('RECORDED','NOT_REQUIRED')
 or d.recipient_snapshot is distinct from jsonb_build_object('recipient_type',r.recipient_type,'guardian_id',r.guardian_id,
 'purpose',r.purpose,'permission_status',r.permission_status,'permission_recorded_at',r.permission_recorded_at,
 'permission_recorded_by_membership_id',r.permission_recorded_by_membership_id,
 'contact_verified_at',r.contact_verified_at,'contact_verified_by_membership_id',r.contact_verified_by_membership_id)
 or r.contact_verified_at>clock_timestamp()
 or (r.permission_status='RECORDED' and (r.permission_recorded_at is null or r.permission_recorded_at>clock_timestamp()))
 or (r.purpose='ATTENDANCE' and (r.recipient_type<>'GUARDIAN' or r.permission_status<>'RECORDED'))
 or (r.recipient_type='STUDENT' and s.phone_e164 is distinct from d.destination)
 or (r.recipient_type='GUARDIAN' and not exists(select 1 from public.guardians g join public.student_guardians l
 on l.institute_id=g.institute_id and l.guardian_id=g.id where g.institute_id=i and g.id=r.guardian_id and g.active
 and g.phone_e164=d.destination and l.student_id=d.student_id and l.active)) then return 'RECIPIENT_CHANGED'; end if;
 if e.attendance_id is not null then
 select x.* into a from app_private.attendance_records x where x.institute_id=i and x.id=e.attendance_id;
 select x.* into sess from public.sessions x where x.institute_id=i and x.id=a.session_id;
 select c.to_status into latest_status from app_private.attendance_corrections c where c.institute_id=i and c.attendance_id=a.id order by c.version desc limit 1;
 if a.id is null or sess.id is null or sess.status not in ('SCHEDULED','COMPLETED')
 or coalesce(latest_status,a.status) is distinct from a.status
 or (a.status='ABSENT' and (sess.status<>'COMPLETED' or not exists(select 1 from app_private.session_finalizations f
 where f.institute_id=i and f.session_id=a.session_id and f.finalised_at=a.recorded_at))) then return 'SOURCE_CHANGED'; end if;
 elsif e.session_change_id is not null then
 select x.* into h from public.session_change_history x where x.institute_id=i and x.id=e.session_change_id;
 select x.* into sess from public.sessions x where x.institute_id=i and x.id=h.session_id;
 select timezone into tz from public.institutes where id=i;
 if h.id is null or sess.id is null or exists(select 1 from public.session_change_history x
 where x.institute_id=i and x.session_id=h.session_id and x.id<>h.id and x.changed_at>=h.changed_at)
 or not exists(select 1 from public.enrolments x where x.institute_id=i and x.student_id=d.student_id and x.class_id=sess.class_id
 and x.start_date<=(h.old_starts_at at time zone tz)::date and (x.end_date is null or x.end_date>(h.old_starts_at at time zone tz)::date))
 then return 'SOURCE_CHANGED'; end if;
 if h.change_type='CANCEL' and sess.status<>'CANCELLED' then return 'SOURCE_CHANGED'; end if;
 if h.change_type='RESCHEDULE' then
 -- Replacement must still be the immediate live successor with the saved time.
 if sess.status<>'RESCHEDULED' or not exists(select 1 from public.sessions x
 where x.institute_id=i and x.class_id=sess.class_id and x.rescheduled_from_session_id=sess.id
 and x.starts_at=h.new_starts_at and x.ends_at=h.new_ends_at and x.status='SCHEDULED'
 and x.ends_at>clock_timestamp()) then return 'SOURCE_CHANGED'; end if;
 end if;
 end if;
 return null;
end $$;
revoke all on function app_private.notification_reservation_failure(uuid,uuid) from public,anon,authenticated;

-- Guard all append operations; institute lock is acquired before lookup.
create function app_private.guard_notification_queue_insert() returns trigger
language plpgsql security invoker set search_path='' as $$
declare prior app_private.notification_queue_events%rowtype; d app_private.notification_deliveries%rowtype; invalid text;
begin
 perform 1 from public.institutes i where i.id=new.institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 select x.* into d from app_private.notification_deliveries x where x.institute_id=new.institute_id and x.id=new.delivery_id;
 if d.id is null or d.initial_status<>'QUEUED' then raise exception 'Original queued intent required' using errcode='23514',detail='NOTIFICATION_QUEUE_STATE'; end if;
 select x.* into prior from app_private.notification_queue_events x where x.institute_id=new.institute_id and x.delivery_id=new.delivery_id order by x.version desc limit 1;
 new.recorded_at:=clock_timestamp();
 if new.version<>coalesce(prior.version,0)+1 or prior.action='BLOCKED' then
 raise exception 'Notification queue version conflict' using errcode='23514',detail='NOTIFICATION_QUEUE_STATE'; end if;
 if new.action in ('RESERVED','BLOCKED') then
 if prior.action='RESERVED' and prior.lease_until>new.recorded_at then
 raise exception 'Active reservation exists' using errcode='23514',detail='NOTIFICATION_QUEUE_STATE'; end if;
 invalid:=app_private.notification_reservation_failure(new.institute_id,new.delivery_id);
 if (new.action='RESERVED' and invalid is not null) or (new.action='BLOCKED' and (invalid is null or new.failure_code is distinct from invalid)) then
 raise exception 'Notification revalidation mismatch' using errcode='23514',detail='NOTIFICATION_QUEUE_STATE'; end if;
 if new.action='RESERVED' then new.lease_until:=new.recorded_at+interval '2 minutes'; end if;
 elsif new.action='RELEASED' then
 if prior.action is distinct from 'RESERVED' or new.reservation_id is distinct from prior.id or prior.lease_until<=new.recorded_at then
 raise exception 'Stale notification reservation' using errcode='23514',detail='NOTIFICATION_QUEUE_STATE'; end if;
 end if;
 return new;
end $$;
revoke all on function app_private.guard_notification_queue_insert() from public,anon,authenticated;
create trigger guard_notification_queue_insert before insert on app_private.notification_queue_events for each row execute function app_private.guard_notification_queue_insert();

create function app_private.reserve_notification_delivery(target_institute_id uuid,request_id uuid,target_delivery_id uuid default null)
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
 if usable then usable:=app_private.notification_reservation_failure(target_institute_id,q.delivery_id) is null; end if;
 return jsonb_build_object('status',q.action,'created',created,'usable',usable,'delivery_id',q.delivery_id,'queue_event_id',q.id,
 'reservation_id',case when q.action='RESERVED' then q.id end,'lease_until',q.lease_until,'failure_code',q.failure_code,
 'delivery_activation','NOT_CONFIGURED');
end $$;
revoke all on function app_private.reserve_notification_delivery(uuid,uuid,uuid) from public,anon,authenticated;

create function app_private.release_notification_reservation(target_institute_id uuid,target_reservation_id uuid)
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
 if prior.id is distinct from original.id or original.lease_until<=clock_timestamp() then return jsonb_build_object('status','STALE_RESERVATION','created',false); end if;
 insert into app_private.notification_queue_events(institute_id,delivery_id,version,action,reservation_id)
 values(target_institute_id,original.delivery_id,prior.version+1,'RELEASED',original.id) returning * into saved;
 return jsonb_build_object('status','RELEASED','created',true,'queue_event_id',saved.id,'delivery_id',saved.delivery_id);
end $$;
revoke all on function app_private.release_notification_reservation(uuid,uuid) from public,anon,authenticated;

-- Reservations are NOT attempts or provider acceptance. Keep API contract
-- stable and expose only actual blocked outcomes, not fabricated sent states.
create or replace view app_private.notification_delivery_state with (security_invoker=true) as
select d.institute_id,d.id as delivery_id,
 case when q.action='BLOCKED' then 'FAILED' else d.initial_status end as delivery_status,
 case when q.action='BLOCKED' then q.failure_code else d.initial_failure_code end as failure_code,
 d.initial_attempt_count as attempt_count,d.initial_provider_reference as provider_reference,
 case when q.action='BLOCKED' then q.recorded_at else d.captured_at end as status_at
from app_private.notification_deliveries d
left join lateral (select x.action,x.failure_code,x.recorded_at from app_private.notification_queue_events x
 where x.institute_id=d.institute_id and x.delivery_id=d.id order by x.version desc limit 1) q on true;
revoke all on app_private.notification_delivery_state from public,anon,authenticated;
