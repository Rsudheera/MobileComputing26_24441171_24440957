-- SCH-MSG: preserve latest deployed class_operation, capture exact history ID after source and audit.
create or replace function app_private.class_operation(target_institute_id uuid, operation text, payload jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 actor uuid; caller uuid:=auth.uid(); sid uuid; tz text; cid uuid; rid uuid; change_id uuid;
 c public.classes%rowtype; s public.sessions%rowtype; f public.class_fee_settings%rowtype;
 old_rule public.class_schedule_rules%rowtype; before_state jsonb; after_state jsonb;
 nm text; code text; subject_name text; grade text; batch_name text; cap integer;
 effective date; amount_value numeric; due_day integer; dow integer; st time; en time; venue text;
 starts timestamptz; ends timestamptz; reason text; local_day date;
 range_start date; range_end date; occ record; candidate_count integer:=0;
 created_ids uuid[]:=array[]::uuid[]; skipped_existing integer:=0; skipped_past integer:=0;
begin
 if caller is null or coalesce(auth.jwt()->>'is_anonymous','false')='true'
 or not app_private.is_owner_admin(target_institute_id) then raise exception 'Not authorized' using errcode='42501'; end if;
 begin sid := (auth.jwt()->>'session_id')::uuid;
 exception when invalid_text_representation then raise exception 'Not authorized' using errcode='42501'; end;
 if sid is null or not exists(select 1 from auth.sessions x where x.id=sid and x.user_id=caller and (x.not_after is null or x.not_after>now()))
 or not exists(select 1 from auth.users u where u.id=caller and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now())) then
 raise exception 'Active session required' using errcode='42501'; end if;
 -- All supported writes serialize per institute, including venue checks and staff changes.
 select i.timezone into tz from public.institutes i where i.id=target_institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Not authorized' using errcode='42501'; end if;
 select m.id into actor from public.institute_memberships m where m.institute_id=target_institute_id and m.user_id=caller and m.role='OWNER_ADMIN' and m.status='ACTIVE' for update;
 if not found then raise exception 'Not authorized' using errcode='42501'; end if;
 if operation in ('CANCEL_SESSION','RESCHEDULE_SESSION') then
 if app_private.lock_people_actor(target_institute_id,'NOTIFICATION_MANAGE') is distinct from actor then
 raise exception 'Not authorized' using errcode='42501'; end if;
 end if;
 if operation is null or operation not in ('CREATE_CLASS','UPDATE_CLASS','ARCHIVE_CLASS','SET_MONTHLY_FEE','SET_SCHEDULE','CREATE_SESSION','CANCEL_SESSION','RESCHEDULE_SESSION','GENERATE_SESSIONS') or payload is null or jsonb_typeof(payload)<>'object' or octet_length(payload::text)>16000 then raise exception 'Invalid operation or payload' using errcode='22023'; end if;
 if operation<>'CREATE_CLASS' then
 cid := (payload->>'class_id')::uuid;
 select x.* into c from public.classes x where x.institute_id=target_institute_id and x.id=cid for update;
 if not found then raise exception 'Class not found' using errcode='22023'; end if;
 if c.archived_at is not null then
 if operation='ARCHIVE_CLASS' then return jsonb_build_object('id',cid,'operation',operation); end if;
 raise exception 'Class archived' using errcode='22023';
 end if;
 end if;
 if operation in ('CREATE_CLASS','UPDATE_CLASS') then
 nm:=btrim(payload->>'name'); code:=upper(btrim(payload->>'class_code')); subject_name:=btrim(payload->>'subject');
 grade:=nullif(btrim(payload->>'grade_level'),''); batch_name:=nullif(btrim(payload->>'batch'),''); cap:=(payload->>'capacity')::integer;
 if nm is null or length(nm) not between 1 and 200 or subject_name is null or length(subject_name) not between 1 and 120 or code is null or length(code) not between 1 and 50 or length(coalesce(grade,''))>100 or length(coalesce(batch_name,''))>100 or cap<=0 then raise exception 'Invalid class details' using errcode='22023'; end if;
 if operation='CREATE_CLASS' then
 insert into public.classes(institute_id,class_code,name,subject,grade_level,batch,capacity) values(target_institute_id,code,nm,subject_name,grade,batch_name,cap) returning id into rid;
 else
 before_state:=to_jsonb(c); rid:=cid;
 update public.classes set class_code=code,name=nm,subject=subject_name,grade_level=grade,batch=batch_name,capacity=cap,updated_at=now() where id=cid;
 end if;
 select to_jsonb(x) into after_state from public.classes x where x.id=rid;
 elsif operation='ARCHIVE_CLASS' then
 if exists(select 1 from public.class_teacher_assignments a where a.institute_id=target_institute_id and a.class_id=cid
 and (a.effective_to is null or (a.effective_to>a.effective_from and a.effective_to>(now() at time zone tz)::date))) then raise exception 'End current or future teacher assignments before archive' using errcode='22023'; end if;
 if exists(select 1 from public.sessions x where x.institute_id=target_institute_id and x.class_id=cid and x.status='SCHEDULED') then raise exception 'Resolve scheduled sessions before archive' using errcode='22023'; end if;
 before_state:=to_jsonb(c); rid:=cid;
 update public.classes set archived_at=now(),updated_at=now() where id=cid;
 after_state:=jsonb_build_object('archived',true);
 elsif operation='SET_MONTHLY_FEE' then
 if coalesce(payload->>'effective_from','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Invalid fee effective date' using errcode='22023'; end if;
 effective:=(payload->>'effective_from')::date; amount_value:=(payload->>'amount')::numeric; due_day:=(payload->>'due_day')::integer;
 if effective is null or effective<(now() at time zone tz)::date or amount_value is null or amount_value<=0 or amount_value>9999999999.99 or amount_value<>round(amount_value,2) or due_day is null or due_day not between 1 and 31 then raise exception 'Invalid fee configuration' using errcode='22023'; end if;
 if exists(select 1 from public.class_fee_settings x where x.institute_id=target_institute_id and x.class_id=cid and x.effective_from>=effective) then raise exception 'Fee versions must be appended chronologically' using errcode='22023'; end if;
 select x.* into f from public.class_fee_settings x where x.institute_id=target_institute_id and x.class_id=cid and x.effective_to is null for update;
 if found then before_state:=to_jsonb(f); update public.class_fee_settings set effective_to=effective where id=f.id; end if;
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,created_by_membership_id) values(target_institute_id,cid,amount_value,'MONTHLY',jsonb_build_object('day',due_day),effective,actor) returning id into rid;
 select to_jsonb(x) into after_state from public.class_fee_settings x where x.id=rid;
 elsif operation='SET_SCHEDULE' then
 if coalesce(payload->>'effective_from','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Invalid timetable effective date' using errcode='22023'; end if;
 if coalesce(payload->>'start_local_time','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9]([.][0-9]{1,6})?)?$' or coalesce(payload->>'end_local_time','') !~ '^([01][0-9]|2[0-3]):[0-5][0-9](:[0-5][0-9]([.][0-9]{1,6})?)?$' then raise exception 'Invalid local timetable time' using errcode='22023'; end if;
 effective:=(payload->>'effective_from')::date; dow:=(payload->>'weekday')::integer; st:=(payload->>'start_local_time')::time; en:=(payload->>'end_local_time')::time; venue:=btrim(payload->>'venue_name');
 if effective is null or effective<(now() at time zone tz)::date or dow is null or dow not between 1 and 7 or st is null or en is null or en<=st or venue is null or length(venue) not between 1 and 200 then raise exception 'Invalid timetable' using errcode='22023'; end if;
 if payload->>'replace_rule_id' is not null then
 select x.* into old_rule from public.class_schedule_rules x where x.id=(payload->>'replace_rule_id')::uuid and x.institute_id=target_institute_id and x.class_id=cid and x.active and x.effective_to is null for update;
 if not found or old_rule.effective_from>=effective then raise exception 'Invalid replacement rule' using errcode='22023'; end if;
 before_state:=to_jsonb(old_rule);
 update public.class_schedule_rules set effective_to=effective where id=old_rule.id;
 end if;
 if exists(select 1 from public.class_schedule_rules x join public.classes q on q.id=x.class_id and q.institute_id=x.institute_id where x.institute_id=target_institute_id and q.archived_at is null and x.active and x.weekday=dow and (x.effective_to is null or x.effective_to>effective) and x.start_local_time<en and x.end_local_time>st and (x.class_id=cid or lower(btrim(x.venue_name))=lower(venue))) then raise exception 'Timetable conflict' using errcode='23P01'; end if;
 insert into public.class_schedule_rules(institute_id,class_id,weekday,start_local_time,end_local_time,venue_name,effective_from) values(target_institute_id,cid,dow,st,en,venue,effective) returning id into rid;
 select to_jsonb(x) into after_state from public.class_schedule_rules x where x.id=rid;
 elsif operation='GENERATE_SESSIONS' then
 -- Date range is institute-local, start inclusive and end exclusive.
 if coalesce(payload->>'from_date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
 or coalesce(payload->>'to_date','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Invalid generation date range' using errcode='22023'; end if;
 range_start:=(payload->>'from_date')::date; range_end:=(payload->>'to_date')::date;
 if range_start<(now() at time zone tz)::date or range_end<=range_start or range_end-range_start>90 then
 raise exception 'Generation requires 1 to 90 local calendar days from today or later' using errcode='22023'; end if;
 -- Institute and class rows are already locked. Use the same serialization as
 -- CREATE_SESSION, SET_SCHEDULE, cancellation and rescheduling.
 for occ in
 select (range_start+d.n) as occurrence_date, r.start_local_time, r.end_local_time, r.venue_name, r.id as rule_id
 from pg_catalog.generate_series(0,range_end-range_start-1) as d(n)
 join public.class_schedule_rules r
 on r.institute_id=target_institute_id and r.class_id=cid and r.active
 and r.weekday=extract(isodow from range_start+d.n)
 and r.effective_from<=range_start+d.n
 and (r.effective_to is null or r.effective_to>range_start+d.n)
 order by d.n,r.start_local_time,r.id
 loop
 candidate_count:=candidate_count+1;
 if candidate_count>200 then raise exception 'At most 200 occurrences per generation request' using errcode='22023'; end if;
 starts:=(occ.occurrence_date+occ.start_local_time) at time zone tz;
 ends:=(occ.occurrence_date+occ.end_local_time) at time zone tz;
 venue:=btrim(occ.venue_name);
 -- Reject local times that do not round-trip (DST gaps, midnight rollover).
 if (starts at time zone tz)<>(occ.occurrence_date+occ.start_local_time)
 or (ends at time zone tz)<>(occ.occurrence_date+occ.end_local_time)
 or (starts at time zone tz)::date<>occ.occurrence_date
 or (ends at time zone tz)::date<>occ.occurrence_date or ends<=starts then
 raise exception 'Invalid local schedule occurrence' using errcode='22023'; end if;
 -- Any status at the same original class/start is an existing occurrence.
 -- Never reopen a cancelled session, recreate a rescheduled original, or rewrite
 -- a manually created session. A changed start is a distinct occurrence.
 if exists(select 1 from public.sessions x where x.institute_id=target_institute_id and x.class_id=cid and x.starts_at=starts) then
 skipped_existing:=skipped_existing+1; continue; end if;
 if starts<=now() then skipped_past:=skipped_past+1; continue; end if;
 -- Any conflict aborts this entire RPC transaction, including earlier inserts.
 if exists(select 1 from public.sessions x where x.institute_id=target_institute_id and x.status in ('SCHEDULED','COMPLETED')
 and x.starts_at<ends and x.ends_at>starts and (x.class_id=cid or lower(btrim(x.venue_name))=lower(venue))) then
 raise exception 'Session conflict' using errcode='23P01'; end if;
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(target_institute_id,cid,occ.occurrence_date,starts,ends,venue) returning id into rid;
 select to_jsonb(x) into after_state from public.sessions x where x.id=rid;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,after_data)
 values(target_institute_id,actor,'GENERATE_SESSIONS','sessions',rid,after_state);
 created_ids:=array_append(created_ids,rid);
 end loop;
 return jsonb_build_object('id',cid,'operation',operation,'created_count',cardinality(created_ids),
 'skipped_existing_count',skipped_existing,'skipped_past_count',skipped_past,'session_ids',to_jsonb(created_ids));
 else
 if operation in ('CANCEL_SESSION','RESCHEDULE_SESSION') then
 select x.* into s from public.sessions x where x.institute_id=target_institute_id and x.class_id=cid and x.id=(payload->>'session_id')::uuid for update;
 if not found or s.status<>'SCHEDULED' or s.finalised_at is not null or s.starts_at<=now() then raise exception 'Only future scheduled sessions may change in this slice' using errcode='22023'; end if;
 reason:=btrim(payload->>'reason'); if reason is null or length(reason) not between 1 and 500 then raise exception 'Reason required' using errcode='22023'; end if;
 before_state:=to_jsonb(s);
 end if;
 if operation in ('CREATE_SESSION','RESCHEDULE_SESSION') then
 -- Require explicit offset or Z; no client/server timezone ambiguity.
 if coalesce(payload->>'starts_at','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]([.][0-9]{1,6})?(Z|[+-][0-9]{2}:[0-9]{2})$' or coalesce(payload->>'ends_at','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T([01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9]([.][0-9]{1,6})?(Z|[+-][0-9]{2}:[0-9]{2})$' then raise exception 'Invalid session timestamp' using errcode='22023'; end if;
 starts:=(payload->>'starts_at')::timestamptz; ends:=(payload->>'ends_at')::timestamptz; venue:=btrim(payload->>'venue_name'); local_day:=(starts at time zone tz)::date;
 if not isfinite(starts) or not isfinite(ends) or starts<=now() or ends<=starts or venue is null or length(venue) not between 1 and 200 or (ends at time zone tz)::date<>local_day then raise exception 'Invalid future session' using errcode='22023'; end if;
 if exists(select 1 from public.sessions x where x.institute_id=target_institute_id and x.status in ('SCHEDULED','COMPLETED') and (s.id is null or x.id<>s.id) and x.starts_at<ends and x.ends_at>starts and (x.class_id=cid or lower(btrim(x.venue_name))=lower(venue))) then raise exception 'Session conflict' using errcode='23P01'; end if;
 end if;
 if operation='CANCEL_SESSION' then
 rid:=s.id; update public.sessions set status='CANCELLED',updated_at=now() where id=s.id;
 insert into public.session_change_history(institute_id,session_id,change_type,old_starts_at,old_ends_at,reason,changed_by_membership_id) values(target_institute_id,s.id,'CANCEL',s.starts_at,s.ends_at,reason,actor) returning id into change_id;
 after_state:=jsonb_build_object('status','CANCELLED');
 else
 if operation='RESCHEDULE_SESSION' then
 update public.sessions set status='RESCHEDULED',updated_at=now() where id=s.id;
 insert into public.session_change_history(institute_id,session_id,change_type,old_starts_at,old_ends_at,new_starts_at,new_ends_at,reason,changed_by_membership_id) values(target_institute_id,s.id,'RESCHEDULE',s.starts_at,s.ends_at,starts,ends,reason,actor) returning id into change_id;
 end if;
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name,rescheduled_from_session_id) values(target_institute_id,cid,local_day,starts,ends,venue,s.id) returning id into rid;
 select to_jsonb(x) into after_state from public.sessions x where x.id=rid;
 end if;
 end if;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,reason,before_data,after_data)
 values(target_institute_id,actor,operation,case when operation='SET_MONTHLY_FEE' then 'class_fee_settings' when operation='SET_SCHEDULE' then 'class_schedule_rules' when operation in ('CREATE_SESSION','CANCEL_SESSION','RESCHEDULE_SESSION') then 'sessions' else 'classes' end,rid,reason,before_state,after_state);
 if change_id is not null then
 perform app_private.capture_notification_event(target_institute_id,
 case operation when 'CANCEL_SESSION' then 'SESSION_CANCELLED' else 'SESSION_RESCHEDULED' end,change_id);
 end if;
 return jsonb_build_object('id',rid,'operation',operation);
end $$;
revoke all on function app_private.class_operation(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function app_private.class_operation(uuid,text,jsonb) to authenticated;

-- Nonbinding affected-recipient preview; no capture, provider or writes.
create function app_private.preview_session_change_notifications(target_institute_id uuid,target_class_id uuid,target_session_id uuid,after_student_id uuid default null,page_size integer default 50)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare s public.sessions%rowtype; tz text; actor uuid; result jsonb;
begin
 if not app_private.is_owner_admin(target_institute_id) then raise exception 'Not authorized' using errcode='42501'; end if;
 actor:=app_private.lock_people_actor(target_institute_id,'NOTIFICATION_MANAGE');
 if not app_private.is_owner_admin(target_institute_id) then raise exception 'Not authorized' using errcode='42501'; end if;
 if page_size is null or page_size not between 1 and 100 then raise exception 'Invalid preview page size' using errcode='22023'; end if;
 select i.timezone into tz from public.institutes i where i.id=target_institute_id;
 select x.* into s from public.sessions x join public.classes c on c.institute_id=x.institute_id and c.id=x.class_id
 where x.institute_id=target_institute_id and x.class_id=target_class_id and x.id=target_session_id and c.archived_at is null;
 if s.id is null or s.status<>'SCHEDULED' or s.finalised_at is not null or s.starts_at<=clock_timestamp()
 or exists(select 1 from app_private.attendance_records a where a.institute_id=target_institute_id and a.session_id=s.id) then
 raise exception 'Only future unmarked scheduled sessions may change' using errcode='22023',detail='INVALID_SESSION_CHANGE_PREVIEW'; end if;
 with roster as (
 select distinct e.student_id from public.enrolments e
 where e.institute_id=target_institute_id and e.class_id=target_class_id and e.start_date<=(s.starts_at at time zone tz)::date
 and (e.end_date is null or e.end_date>(s.starts_at at time zone tz)::date)
 ), classified as (
 select x.student_id,st.student_code,st.full_name as student_name,r.recipient_type,
 case when r.id is null then 'RECIPIENT_UNAVAILABLE'
 when not st.active or r.permission_status not in ('RECORDED','NOT_REQUIRED')
 or (r.permission_status='RECORDED' and r.permission_recorded_at is null)
 or r.contact_verified_at>clock_timestamp() or r.permission_recorded_at>clock_timestamp()
 or (r.recipient_type='STUDENT' and st.phone_e164 is distinct from r.destination)
 or (r.recipient_type='GUARDIAN' and not exists(select 1 from public.guardians g join public.student_guardians l
 on l.institute_id=g.institute_id and l.guardian_id=g.id where g.institute_id=target_institute_id and g.id=r.guardian_id
 and g.active and g.phone_e164=r.destination and l.student_id=x.student_id and l.active))
 then 'CONTACT_PERMISSION_INVALID' else 'READY' end as recipient_status,
 r.destination
 from roster x join public.students st on st.institute_id=target_institute_id and st.id=x.student_id
 left join public.student_notification_recipients r on r.institute_id=target_institute_id and r.student_id=x.student_id and r.purpose='CLASS_CHANGE' and r.channel='SMS' and r.active
 ), page as (
 select student_id,student_code,student_name,recipient_type,recipient_status,
 case when recipient_status='READY' then '***'||right(destination,4) end as destination_masked
 from classified where after_student_id is null or student_id>after_student_id order by student_id limit page_size
 )
 select jsonb_build_object('status','PREVIEW','binding',false,'institute_id',target_institute_id,'class_id',target_class_id,'session_id',target_session_id,
 'session_date',(s.starts_at at time zone tz)::date,'timezone',tz,'delivery_activation','NOT_CONFIGURED',
 'summary',(select jsonb_build_object('affected_count',count(*),'ready_count',count(*) filter(where recipient_status='READY'),'unavailable_count',count(*) filter(where recipient_status<>'READY')) from classified),
 'items',(select coalesce(jsonb_agg(to_jsonb(p) order by p.student_id),'[]'::jsonb) from page p),
 'has_more',exists(select 1 from classified where student_id>(select student_id from page order by student_id desc limit 1)),
 'next_after_student_id',case when exists(select 1 from classified where student_id>(select student_id from page order by student_id desc limit 1)) then (select student_id from page order by student_id desc limit 1) end) into result;
 return result;
end $$;
revoke all on function app_private.preview_session_change_notifications(uuid,uuid,uuid,uuid,integer) from public,anon,authenticated;
grant execute on function app_private.preview_session_change_notifications(uuid,uuid,uuid,uuid,integer) to authenticated;
create function public.preview_session_change_notifications(target_institute_id uuid,target_class_id uuid,target_session_id uuid,after_student_id uuid default null,page_size integer default 50)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.preview_session_change_notifications(target_institute_id,target_class_id,target_session_id,after_student_id,page_size)
$$;
revoke all on function public.preview_session_change_notifications(uuid,uuid,uuid,uuid,integer) from public,anon,authenticated;
grant execute on function public.preview_session_change_notifications(uuid,uuid,uuid,uuid,integer) to authenticated;
