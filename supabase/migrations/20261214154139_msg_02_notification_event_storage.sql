-- MSG-02.1: durable, immutable source event and recipient snapshots.
-- No producer hooks, public write API, delivery worker or external calls.
create table app_private.notification_events (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null references public.institutes(id) on delete restrict,
 event_type text not null,
 source_id uuid not null,
 payment_id uuid,
 attendance_id uuid,
 session_change_id uuid references public.session_change_history(id) on delete restrict,
 source_actor_membership_id uuid not null,
 occurred_at timestamptz not null check(isfinite(occurred_at)),
 captured_at timestamptz not null default clock_timestamp() check(isfinite(captured_at)),
 template_version integer not null,
 preference_version integer not null check(preference_version>=0),
 notification_enabled boolean not null,
 requested_sms_sender text,
 unique(institute_id,id),
 unique(institute_id,event_type,source_id),
 foreign key(event_type,template_version) references app_private.notification_templates(event_type,version) on delete restrict,
 foreign key(institute_id,payment_id) references public.payment_transactions(institute_id,id) on delete restrict,
 foreign key(institute_id,attendance_id) references app_private.attendance_records(institute_id,id) on delete restrict,
 foreign key(institute_id,source_actor_membership_id) references public.institute_memberships(institute_id,id) on delete restrict,
 check(num_nonnulls(payment_id,attendance_id,session_change_id)=1),
 check(source_id=coalesce(payment_id,attendance_id,session_change_id)),
 check((event_type='PAYMENT_CONFIRMED' and payment_id is not null)
 or (event_type in ('ATTENDANCE_PRESENT','ATTENDANCE_ABSENT') and attendance_id is not null)
 or (event_type in ('SESSION_CANCELLED','SESSION_RESCHEDULED') and session_change_id is not null))
);
create index notification_events_tenant_capture_idx on app_private.notification_events(institute_id,captured_at desc,id);
create index notification_events_payment_idx on app_private.notification_events(institute_id,payment_id) where payment_id is not null;
create index notification_events_attendance_idx on app_private.notification_events(institute_id,attendance_id) where attendance_id is not null;
create index notification_events_change_idx on app_private.notification_events(session_change_id) where session_change_id is not null;
create index notification_events_actor_idx on app_private.notification_events(institute_id,source_actor_membership_id);

-- Each target is the original delivery intent, including visible failures
-- and deliberate suppression. Later attempts/status history are separate.
create table app_private.notification_deliveries (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null,
 event_id uuid not null,
 student_id uuid not null,
 channel text not null default 'SMS' check(channel='SMS'),
 recipient_id uuid references public.student_notification_recipients(id) on delete restrict,
 recipient_snapshot jsonb,
 destination text,
 message_body text,
 sms_metadata jsonb,
 initial_status text not null check(initial_status in ('QUEUED','FAILED','SUPPRESSED')),
 initial_failure_code text check(initial_failure_code in ('PREFERENCE_DISABLED','RECIPIENT_UNAVAILABLE','CONTACT_PERMISSION_INVALID','RENDER_INVALID')),
 initial_attempt_count integer not null default 0 check(initial_attempt_count=0),
 initial_provider_reference text check(initial_provider_reference is null),
 captured_at timestamptz not null default clock_timestamp() check(isfinite(captured_at)),
 unique(institute_id,id),
 unique(institute_id,event_id,student_id,channel),
 unique(institute_id,event_id,recipient_id,channel),
 foreign key(institute_id,event_id) references app_private.notification_events(institute_id,id) on delete restrict,
 foreign key(institute_id,student_id) references public.students(institute_id,id) on delete restrict,
 check((recipient_id is null and recipient_snapshot is null and destination is null) or
 (recipient_id is not null and recipient_snapshot is not null and jsonb_typeof(recipient_snapshot)='object' and destination is not null)),
 check((initial_status='QUEUED' and initial_failure_code is null and recipient_id is not null
 and message_body is not null and length(message_body) between 1 and 4000 and sms_metadata is not null and jsonb_typeof(sms_metadata)='object')
 or (initial_status='FAILED' and initial_failure_code is not null and initial_failure_code in ('RECIPIENT_UNAVAILABLE','CONTACT_PERMISSION_INVALID','RENDER_INVALID') and message_body is null and sms_metadata is null)
 or (initial_status='SUPPRESSED' and initial_failure_code is not null and initial_failure_code='PREFERENCE_DISABLED' and recipient_id is null and message_body is null and sms_metadata is null))
);
create index notification_deliveries_recipient_idx on app_private.notification_deliveries(recipient_id) where recipient_id is not null;
create index notification_deliveries_student_idx on app_private.notification_deliveries(institute_id,student_id,captured_at desc,id);
create index notification_deliveries_status_idx on app_private.notification_deliveries(institute_id,initial_status,captured_at,id);
alter table app_private.notification_events enable row level security;
alter table app_private.notification_deliveries enable row level security;
revoke all on app_private.notification_events,app_private.notification_deliveries from public,anon,authenticated;
create function app_private.reject_notification_evidence_change() returns trigger
language plpgsql security invoker set search_path='' as $$
begin raise exception 'Notification source and recipient evidence is immutable' using errcode='55000'; end $$;
revoke all on function app_private.reject_notification_evidence_change() from public,anon,authenticated;
create trigger reject_notification_event_change before update or delete on app_private.notification_events for each row execute function app_private.reject_notification_evidence_change();
create trigger reject_notification_event_truncate before truncate on app_private.notification_events for each statement execute function app_private.reject_notification_evidence_change();
create trigger reject_notification_delivery_change before update or delete on app_private.notification_deliveries for each row execute function app_private.reject_notification_evidence_change();
create trigger reject_notification_delivery_truncate before truncate on app_private.notification_deliveries for each statement execute function app_private.reject_notification_evidence_change();

-- Existing source/recipient tables use globally unique IDs, not a
-- composite unique key in every case. Enforce scope without changing them.
create function app_private.guard_notification_evidence_insert() returns trigger
language plpgsql security invoker set search_path='' as $$
declare ev app_private.notification_events%rowtype; rec public.student_notification_recipients%rowtype; required_purpose text;
begin
 if tg_table_name='notification_events' then
  if new.payment_id is not null and not exists(select 1 from public.payment_transactions p
   where p.institute_id=new.institute_id and p.id=new.payment_id
   and p.collected_by_membership_id=new.source_actor_membership_id and p.collected_at=new.occurred_at)
   or new.attendance_id is not null and not exists(select 1 from app_private.attendance_records a
   where a.institute_id=new.institute_id and a.id=new.attendance_id
   and a.recorded_by_membership_id=new.source_actor_membership_id and a.recorded_at=new.occurred_at
   and ((new.event_type='ATTENDANCE_PRESENT' and a.status='PRESENT') or (new.event_type='ATTENDANCE_ABSENT' and a.status='ABSENT'))) then
   raise exception 'Notification source scope mismatch' using errcode='23514',detail='NOTIFICATION_SOURCE_SCOPE'; end if;
  if new.session_change_id is not null and not exists(select 1 from public.session_change_history h
   where h.id=new.session_change_id and h.institute_id=new.institute_id
   and h.changed_by_membership_id=new.source_actor_membership_id and h.changed_at=new.occurred_at
   and ((new.event_type='SESSION_CANCELLED' and h.change_type='CANCEL') or (new.event_type='SESSION_RESCHEDULED' and h.change_type='RESCHEDULE'))) then
   raise exception 'Notification source scope mismatch' using errcode='23514',detail='NOTIFICATION_SOURCE_SCOPE'; end if;
 else
  select e.* into ev from app_private.notification_events e where e.institute_id=new.institute_id and e.id=new.event_id;
  if ev.id is null or (new.initial_status='SUPPRESSED') is distinct from (not ev.notification_enabled) then
   raise exception 'Notification event scope or preference mismatch' using errcode='23514',detail='NOTIFICATION_TARGET_SCOPE'; end if;
  if ev.payment_id is not null and not exists(select 1 from public.payment_transactions p where p.institute_id=new.institute_id and p.id=ev.payment_id and p.student_id=new.student_id)
    or ev.attendance_id is not null and not exists(select 1 from app_private.attendance_records a where a.institute_id=new.institute_id and a.id=ev.attendance_id and a.student_id=new.student_id) then
   raise exception 'Notification target scope mismatch' using errcode='23514',detail='NOTIFICATION_TARGET_SCOPE'; end if;
  if ev.session_change_id is not null and not exists(
   select 1 from public.session_change_history h join public.sessions s on s.institute_id=h.institute_id and s.id=h.session_id
   join public.institutes i on i.id=h.institute_id join public.enrolments e on e.institute_id=s.institute_id and e.class_id=s.class_id
   where h.institute_id=new.institute_id and h.id=ev.session_change_id and e.student_id=new.student_id
   and e.start_date<=(h.old_starts_at at time zone i.timezone)::date
   and (e.end_date is null or e.end_date>(h.old_starts_at at time zone i.timezone)::date)) then
   raise exception 'Notification target scope mismatch' using errcode='23514',detail='NOTIFICATION_TARGET_SCOPE'; end if;
  if new.recipient_id is not null then
   required_purpose:=case when ev.payment_id is not null then 'PAYMENT' when ev.attendance_id is not null then 'ATTENDANCE' else 'CLASS_CHANGE' end;
   select r.* into rec from public.student_notification_recipients r where r.id=new.recipient_id and r.institute_id=new.institute_id
    and r.student_id=new.student_id and r.purpose=required_purpose and r.channel=new.channel and r.active;
   if rec.id is null or rec.destination is distinct from new.destination
    or new.recipient_snapshot is distinct from jsonb_build_object('recipient_type',rec.recipient_type,'guardian_id',rec.guardian_id,
     'purpose',rec.purpose,'permission_status',rec.permission_status,'permission_recorded_at',rec.permission_recorded_at,
     'permission_recorded_by_membership_id',rec.permission_recorded_by_membership_id,
     'contact_verified_at',rec.contact_verified_at,'contact_verified_by_membership_id',rec.contact_verified_by_membership_id) then
    raise exception 'Notification recipient scope mismatch' using errcode='23514',detail='NOTIFICATION_TARGET_SCOPE'; end if;
  end if;
 end if;
 return new;
end $$;
revoke all on function app_private.guard_notification_evidence_insert() from public,anon,authenticated;
create trigger guard_notification_event_insert before insert on app_private.notification_events for each row execute function app_private.guard_notification_evidence_insert();
create trigger guard_notification_delivery_insert before insert on app_private.notification_deliveries for each row execute function app_private.guard_notification_evidence_insert();

-- Trusted producer interface: derives all values from authoritative records.
-- Call once per source after the business row exists, inside the same
-- transaction or via a durable post-commit producer. External workers may
-- only see committed rows. No client execute grants or external I/O.
create function app_private.capture_notification_event(target_institute_id uuid,target_event_type text,target_source_id uuid)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare inst public.institutes%rowtype; ev app_private.notification_events%rowtype; pay public.payment_transactions%rowtype;
 att app_private.attendance_records%rowtype; change_row public.session_change_history%rowtype; sess public.sessions%rowtype;
 stu public.students%rowtype; rec public.student_notification_recipients%rowtype; cls public.classes%rowtype;
 pref jsonb; vals jsonb; rendered jsonb; snapshot jsonb; dest text; code text; state text; purpose_value text;
 source_actor uuid; source_time timestamptz; targets uuid[]; student_key uuid; old_date date;
 template_no integer; enabled boolean; class_summary text; new_event boolean:=false;
begin
 if target_institute_id is null or target_source_id is null or target_event_type is null or target_event_type not in
 ('PAYMENT_CONFIRMED','SESSION_CANCELLED','SESSION_RESCHEDULED','ATTENDANCE_PRESENT','ATTENDANCE_ABSENT') then
 raise exception 'Invalid notification source' using errcode='22023',detail='INVALID_NOTIFICATION_SOURCE'; end if;
 select i.* into inst from public.institutes i where i.id=target_institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 select x.* into ev from app_private.notification_events x where x.institute_id=target_institute_id and x.event_type=target_event_type and x.source_id=target_source_id;
 if not found then
   -- Validate exact source/tenant/type. No arbitrary caller payload or recipient.
   if target_event_type='PAYMENT_CONFIRMED' then
     select t.* into pay from public.payment_transactions t where t.institute_id=target_institute_id and t.id=target_source_id;
     if pay.id is null then raise exception 'Payment source not found' using errcode='22023',detail='INVALID_NOTIFICATION_SOURCE'; end if;
     if (select coalesce(sum(a.amount),0) from public.payment_allocations a where a.institute_id=target_institute_id and a.transaction_id=pay.id and a.student_id=pay.student_id) is distinct from pay.amount then
      raise exception 'Fully materialized payment source required' using errcode='22023',detail='INVALID_NOTIFICATION_SOURCE'; end if;
     source_actor:=pay.collected_by_membership_id; source_time:=pay.collected_at; targets:=array[pay.student_id]; purpose_value:='PAYMENT';
     -- A single receipt may settle many class/period allocations.
     select string_agg(c.name||' ('||to_char(o.period_start,'YYYY-MM-DD')||' to '||to_char(o.period_end-1,'YYYY-MM-DD')||')',
       '; ' order by o.period_start,c.id,o.id) into class_summary
     from public.payment_allocations a join public.fee_obligations o
     on o.institute_id=a.institute_id and o.student_id=a.student_id and o.id=a.obligation_id
     join public.classes c on c.institute_id=o.institute_id and c.id=o.class_id
     where a.institute_id=target_institute_id and a.transaction_id=pay.id and a.student_id=pay.student_id;
     vals:=jsonb_build_object('institute_name',inst.name,'receipt_number',pay.receipt_number,
       'amount_lkr',to_char(pay.amount,'FM999999999990.00'),'class_period_summary',class_summary,
       'payment_date',to_char(pay.collected_at at time zone inst.timezone,'YYYY-MM-DD'));
   elsif target_event_type in ('ATTENDANCE_PRESENT','ATTENDANCE_ABSENT') then
     select a.* into att from app_private.attendance_records a where a.institute_id=target_institute_id and a.id=target_source_id;
     if att.id is null or (target_event_type='ATTENDANCE_PRESENT' and att.status<>'PRESENT')
       or (target_event_type='ATTENDANCE_ABSENT' and att.status<>'ABSENT') then
     raise exception 'Attendance source not found or status mismatch' using errcode='22023',detail='INVALID_NOTIFICATION_SOURCE'; end if;
     select s.* into sess from public.sessions s where s.institute_id=att.institute_id and s.class_id=att.class_id and s.id=att.session_id;
     if sess.id is null or sess.status not in ('SCHEDULED','COMPLETED') or
       (att.status='ABSENT' and (sess.status<>'COMPLETED' or sess.finalised_at is null
        or not exists(select 1 from app_private.session_finalizations f where f.institute_id=att.institute_id
         and f.session_id=att.session_id and f.finalised_at=att.recorded_at))) then
     raise exception 'Held attendance source required' using errcode='22023',detail='INVALID_NOTIFICATION_SOURCE'; end if;
     select c.* into cls from public.classes c where c.institute_id=att.institute_id and c.id=att.class_id;
     select s.* into stu from public.students s where s.institute_id=att.institute_id and s.id=att.student_id;
     source_actor:=att.recorded_by_membership_id; source_time:=att.recorded_at; targets:=array[att.student_id]; purpose_value:='ATTENDANCE';
     vals:=jsonb_build_object('institute_name',inst.name,'student_name',stu.full_name,'class_name',cls.name,
       'session_date',to_char(sess.session_date,'YYYY-MM-DD'));
     if att.status='PRESENT' then vals:=vals||jsonb_build_object('check_in_time',to_char(att.recorded_at at time zone inst.timezone,'HH24:MI')); end if;
   else
     select h.* into change_row from public.session_change_history h where h.institute_id=target_institute_id and h.id=target_source_id;
     if change_row.id is null or (target_event_type='SESSION_CANCELLED' and change_row.change_type<>'CANCEL')
       or (target_event_type='SESSION_RESCHEDULED' and change_row.change_type<>'RESCHEDULE') then
     raise exception 'Schedule change source not found or type mismatch' using errcode='22023',detail='INVALID_NOTIFICATION_SOURCE'; end if;
     select s.* into sess from public.sessions s where s.institute_id=change_row.institute_id and s.id=change_row.session_id;
     select c.* into cls from public.classes c where c.institute_id=sess.institute_id and c.id=sess.class_id;
     old_date:=(change_row.old_starts_at at time zone inst.timezone)::date;
     -- Freeze the affected old-session roster at capture time. Producers must
     -- call immediately with the committed change, not reconstruct history later.
     select coalesce(array_agg(distinct e.student_id order by e.student_id),array[]::uuid[]) into targets
     from public.enrolments e where e.institute_id=target_institute_id and e.class_id=sess.class_id
       and e.start_date<=old_date and (e.end_date is null or e.end_date>old_date);
     source_actor:=change_row.changed_by_membership_id; source_time:=change_row.changed_at; purpose_value:='CLASS_CHANGE';
     vals:=jsonb_build_object('institute_name',inst.name,'class_name',cls.name,
       'old_schedule',to_char(change_row.old_starts_at at time zone inst.timezone,'YYYY-MM-DD HH24:MI')||' - '||to_char(change_row.old_ends_at at time zone inst.timezone,'YYYY-MM-DD HH24:MI'));
     if target_event_type='SESSION_RESCHEDULED' then vals:=vals||jsonb_build_object('new_schedule',
       to_char(change_row.new_starts_at at time zone inst.timezone,'YYYY-MM-DD HH24:MI')||' - '||to_char(change_row.new_ends_at at time zone inst.timezone,'YYYY-MM-DD HH24:MI')); end if;
   end if;
   pref:=app_private.resolve_notification_preferences(target_institute_id);
   enabled:=case target_event_type when 'ATTENDANCE_PRESENT' then (pref->>'attendance_present_enabled')::boolean
      when 'ATTENDANCE_ABSENT' then (pref->>'attendance_absent_enabled')::boolean else true end;
   select max(t.version) into template_no from app_private.notification_templates t where t.event_type=target_event_type;
   if template_no is null then raise exception 'Notification catalog missing' using errcode='55000'; end if;
   insert into app_private.notification_events(institute_id,event_type,source_id,payment_id,attendance_id,session_change_id,
     source_actor_membership_id,occurred_at,template_version,preference_version,notification_enabled,requested_sms_sender)
   values(target_institute_id,target_event_type,target_source_id,pay.id,att.id,change_row.id,source_actor,source_time,
     template_no,(pref->>'version')::integer,enabled,pref->>'requested_sms_sender') returning * into ev;
   new_event:=true;
   foreach student_key in array targets loop
     rec:=null; snapshot:=null; rendered:=null; dest:=null; code:=null;
     if not enabled then state:='SUPPRESSED'; code:='PREFERENCE_DISABLED';
     else
       select s.* into stu from public.students s where s.institute_id=target_institute_id and s.id=student_key;
       select x.* into rec from public.student_notification_recipients x where x.institute_id=target_institute_id
         and x.student_id=student_key and x.purpose=purpose_value and x.channel='SMS' and x.active;
       if rec.id is null then state:='FAILED'; code:='RECIPIENT_UNAVAILABLE';
       elsif not coalesce(stu.active,false) or rec.permission_status not in ('RECORDED','NOT_REQUIRED')
        or (rec.permission_status='RECORDED' and rec.permission_recorded_at is null)
        or rec.contact_verified_at>clock_timestamp()
        or (rec.permission_recorded_at is not null and rec.permission_recorded_at>clock_timestamp())
        or (purpose_value='ATTENDANCE' and (rec.recipient_type<>'GUARDIAN' or rec.permission_status<>'RECORDED'))
        or (rec.recipient_type='STUDENT' and stu.phone_e164 is distinct from rec.destination)
        or (rec.recipient_type='GUARDIAN' and not exists(select 1 from public.guardians g join public.student_guardians l
           on l.institute_id=g.institute_id and l.guardian_id=g.id
           where g.institute_id=target_institute_id and g.id=rec.guardian_id and g.active and g.phone_e164=rec.destination
           and l.student_id=student_key and l.active)) then
          state:='FAILED'; code:='CONTACT_PERMISSION_INVALID'; rec:=null;
       else
         dest:=rec.destination;
         snapshot:=jsonb_build_object('recipient_type',rec.recipient_type,'guardian_id',rec.guardian_id,
           'purpose',rec.purpose,'permission_status',rec.permission_status,'permission_recorded_at',rec.permission_recorded_at,
           'permission_recorded_by_membership_id',rec.permission_recorded_by_membership_id,
           'contact_verified_at',rec.contact_verified_at,'contact_verified_by_membership_id',rec.contact_verified_by_membership_id);
         begin
           rendered:=app_private.render_notification_template(target_event_type,template_no,vals);
           state:='QUEUED';
         exception when invalid_parameter_value then
           rendered:=null; state:='FAILED'; code:='RENDER_INVALID';
         end;
       end if;
     end if;
     insert into app_private.notification_deliveries(institute_id,event_id,student_id,recipient_id,recipient_snapshot,destination,message_body,sms_metadata,initial_status,initial_failure_code)
     values(target_institute_id,ev.id,student_key,rec.id,snapshot,dest,rendered->>'body',rendered->'sms',state,code);
   end loop;
 end if;
 -- No body, contact, permission or provider secret in the producer response.
 return jsonb_build_object('status',case when new_event then 'CAPTURED' else 'EXISTING' end,'created',new_event,
 'event_id',ev.id,'event_type',ev.event_type,'source_id',ev.source_id,
 'delivery_activation','NOT_CONFIGURED','summary',
 (select jsonb_build_object('target_count',count(*),'queued_count',count(*) filter(where d.initial_status='QUEUED'),
 'failed_count',count(*) filter(where d.initial_status='FAILED'),'suppressed_count',count(*) filter(where d.initial_status='SUPPRESSED'))
 from app_private.notification_deliveries d where d.institute_id=target_institute_id and d.event_id=ev.id));
end $$;
revoke all on function app_private.capture_notification_event(uuid,text,uuid) from public,anon,authenticated;
