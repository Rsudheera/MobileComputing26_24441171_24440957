-- PER-03.3: reviewed candidate, no hosted deployment until merge.
-- Depends on tracked teacher operations and recurring class operations.
create table public.class_teacher_assignments (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null,
 class_id uuid not null,
 teacher_id uuid not null,
 effective_from date not null,
 effective_to date,
 created_at timestamptz not null default now(),
 foreign key(institute_id,class_id) references public.classes(institute_id,id) on delete restrict,
 foreign key(institute_id,teacher_id) references public.teachers(institute_id,id) on delete restrict,
 -- Equal endpoints retain a cancelled future assignment without an active day.
 check(isfinite(effective_from) and (effective_to is null or (isfinite(effective_to) and effective_to>=effective_from)))
);
create index class_teacher_class_idx on public.class_teacher_assignments(institute_id,class_id,effective_from,teacher_id);
create index class_teacher_teacher_idx on public.class_teacher_assignments(institute_id,teacher_id,effective_from,class_id);
alter table public.class_teacher_assignments enable row level security;
revoke all on public.class_teacher_assignments from public,anon,authenticated;
grant select on public.class_teacher_assignments to authenticated;
create policy class_teacher_owner_read on public.class_teacher_assignments for select to authenticated
 using(app_private.is_owner_admin(institute_id));

-- Serialize trusted insert/update overlap checks through the class row, as
-- with fee periods. Normal RPC writes additionally serialize on institute.
create function app_private.guard_teacher_assignment_period() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 perform 1 from public.classes c where c.institute_id=new.institute_id and c.id=new.class_id for update;
 if not found then raise exception 'Class not found' using errcode='23503'; end if;
 if exists(select 1 from public.class_teacher_assignments a where a.institute_id=new.institute_id and a.class_id=new.class_id and a.teacher_id=new.teacher_id and a.id<>new.id
 and daterange(a.effective_from,a.effective_to,'[)') && daterange(new.effective_from,new.effective_to,'[)')) then
   raise exception 'Overlapping teacher assignment' using errcode='23P01';
 end if;
 return new;
end $$;
create trigger guard_teacher_assignment_period before insert or update on public.class_teacher_assignments
 for each row execute function app_private.guard_teacher_assignment_period();
revoke all on function app_private.guard_teacher_assignment_period() from public,anon,authenticated;

create function app_private.teacher_assignment_operation(target_institute_id uuid, operation text, payload jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 caller uuid:=auth.uid(); sid uuid; actor uuid; tz text; today date;
 cid uuid; tid uuid; aid uuid; start_day date; end_day date;
 old_row public.class_teacher_assignments%rowtype; new_row public.class_teacher_assignments%rowtype;
 allowed_keys text[];
begin
 if caller is null or coalesce(auth.jwt()->>'is_anonymous','false')='true'
 or not app_private.is_owner_admin(target_institute_id) then raise exception 'Not authorized' using errcode='42501'; end if;
 begin sid:=(auth.jwt()->>'session_id')::uuid;
 exception when invalid_text_representation then raise exception 'Not authorized' using errcode='42501'; end;
 if sid is null or not exists(select 1 from auth.sessions s where s.id=sid and s.user_id=caller and (s.not_after is null or s.not_after>now()))
 or not exists(select 1 from auth.users u where u.id=caller and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now())) then
 raise exception 'Active session required' using errcode='42501'; end if;
 select i.timezone into tz from public.institutes i where i.id=target_institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Not authorized' using errcode='42501'; end if;
 select m.id into actor from public.institute_memberships m where m.institute_id=target_institute_id and m.user_id=caller and m.role='OWNER_ADMIN' and m.status='ACTIVE' for update;
 if not found then raise exception 'Not authorized' using errcode='42501'; end if;
 today:=(now() at time zone tz)::date;
 if operation is null or operation not in ('ASSIGN_TEACHER','REMOVE_TEACHER_ASSIGNMENT') or payload is null or jsonb_typeof(payload)<>'object' or octet_length(payload::text)>16000 then raise exception 'Invalid assignment operation or payload' using errcode='22023'; end if;
 allowed_keys:=case operation when 'ASSIGN_TEACHER' then array['class_id','teacher_id','effective_from','effective_to'] else array['assignment_id','effective_to'] end;
 if exists(select 1 from jsonb_object_keys(payload) as k(key) where not(k.key=any(allowed_keys))) then raise exception 'Unexpected assignment field' using errcode='22023'; end if;
 begin
 if operation='ASSIGN_TEACHER' then
   if jsonb_typeof(payload->'class_id') is distinct from 'string' or jsonb_typeof(payload->'teacher_id') is distinct from 'string'
    or coalesce(payload->>'effective_from','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Invalid assignment input' using errcode='22023'; end if;
   cid:=(payload->>'class_id')::uuid; tid:=(payload->>'teacher_id')::uuid; start_day:=(payload->>'effective_from')::date;
 else
   if jsonb_typeof(payload->'assignment_id') is distinct from 'string' then raise exception 'Invalid assignment identifier' using errcode='22023'; end if;
   aid:=(payload->>'assignment_id')::uuid;
 end if;
 if payload->>'effective_to' is not null then
   if coalesce(payload->>'effective_to','') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Invalid end date' using errcode='22023'; end if;
   end_day:=(payload->>'effective_to')::date;
 end if;
 exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow then raise exception 'Invalid assignment identifier or date' using errcode='22023'; end;
 if operation='ASSIGN_TEACHER' then
   if start_day<today or (end_day is not null and end_day<=start_day) then raise exception 'Invalid assignment period' using errcode='22023'; end if;
   perform 1 from public.classes c where c.institute_id=target_institute_id and c.id=cid and c.archived_at is null for update;
   if not found then raise exception 'Active class not found' using errcode='22023'; end if;
   perform 1 from public.teachers t where t.institute_id=target_institute_id and t.id=tid and t.active for update;
   if not found then raise exception 'Active teacher not found' using errcode='22023'; end if;
   insert into public.class_teacher_assignments(institute_id,class_id,teacher_id,effective_from,effective_to)
    values(target_institute_id,cid,tid,start_day,end_day) returning * into new_row;
 else
   if end_day is null then raise exception 'End date required' using errcode='22023'; end if;
   select a.* into old_row from public.class_teacher_assignments a where a.institute_id=target_institute_id and a.id=aid for update;
   if not found then raise exception 'Assignment not found' using errcode='22023'; end if;
   -- Identical replay is safe, including a past end date on a closed row.
   if old_row.effective_to=end_day then return jsonb_build_object('id',aid,'operation',operation); end if;
   if end_day<today or end_day<old_row.effective_from or (old_row.effective_to is not null and end_day>old_row.effective_to) then raise exception 'Cannot rewrite historical period or extend assignment' using errcode='22023'; end if;
   update public.class_teacher_assignments set effective_to=end_day where institute_id=target_institute_id and id=aid returning * into new_row;
 end if;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,operation,'class_teacher_assignments',new_row.id,
 case when operation='REMOVE_TEACHER_ASSIGNMENT' then to_jsonb(old_row) else null end,to_jsonb(new_row));
 return jsonb_build_object('id',new_row.id,'operation',operation);
end $$;
revoke all on function app_private.teacher_assignment_operation(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function app_private.teacher_assignment_operation(uuid,text,jsonb) to authenticated;
create function public.teacher_assignment_operation(target_institute_id uuid, operation text, payload jsonb)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.teacher_assignment_operation(target_institute_id,operation,payload)
$$;
revoke all on function public.teacher_assignment_operation(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.teacher_assignment_operation(uuid,text,jsonb) to authenticated;

-- Preserve existing public wrappers and extend archive guards only.
create or replace function app_private.teacher_operation(target_institute_id uuid, operation text, payload jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 caller uuid:=auth.uid(); sid uuid; actor uuid; tid uuid; locked_institute uuid;
 old_teacher public.teachers%rowtype; new_teacher public.teachers%rowtype;
 code text; nm text; phone text; mail text; subject_list text[]; before_state jsonb; after_state jsonb;
 allowed_keys text[];
begin
 if caller is null or coalesce(auth.jwt()->>'is_anonymous','false')='true'
 or not app_private.is_owner_admin(target_institute_id) then
   raise exception 'Not authorized' using errcode='42501'; end if;
 begin sid:=(auth.jwt()->>'session_id')::uuid;
 exception when invalid_text_representation then raise exception 'Not authorized' using errcode='42501'; end;
 if sid is null or not exists(select 1 from auth.sessions s where s.id=sid and s.user_id=caller and (s.not_after is null or s.not_after>now()))
 or not exists(select 1 from auth.users u where u.id=caller and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now())) then
   raise exception 'Active session required' using errcode='42501'; end if;
 -- Same lock order as class/staff operations, and future assignment writes.
 select i.id into locked_institute from public.institutes i where i.id=target_institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Not authorized' using errcode='42501'; end if;
 select m.id into actor from public.institute_memberships m where m.institute_id=target_institute_id and m.user_id=caller and m.role='OWNER_ADMIN' and m.status='ACTIVE' for update;
 if not found then raise exception 'Not authorized' using errcode='42501'; end if;
 if operation is null or operation not in ('CREATE_TEACHER','UPDATE_TEACHER','ARCHIVE_TEACHER')
 or payload is null or jsonb_typeof(payload)<>'object' or octet_length(payload::text)>16000 then
   raise exception 'Invalid teacher operation or payload' using errcode='22023'; end if;
 allowed_keys:=case operation when 'CREATE_TEACHER' then array['teacher_code','full_name','phone','email','subjects']
 when 'UPDATE_TEACHER' then array['teacher_id','teacher_code','full_name','phone','email','subjects']
 else array['teacher_id'] end;
 if exists(select 1 from jsonb_object_keys(payload) as k(key) where not (k.key=any(allowed_keys))) then
   raise exception 'Unexpected teacher payload field' using errcode='22023'; end if;
 if operation<>'CREATE_TEACHER' then
   if jsonb_typeof(payload->'teacher_id') is distinct from 'string' then raise exception 'Invalid teacher identifier' using errcode='22023'; end if;
   begin tid:=(payload->>'teacher_id')::uuid;
   exception when invalid_text_representation then raise exception 'Invalid teacher identifier' using errcode='22023'; end;
   select t.* into old_teacher from public.teachers t where t.institute_id=target_institute_id and t.id=tid for update;
   if not found then raise exception 'Teacher not found' using errcode='22023'; end if;
   if not old_teacher.active then
     if operation='ARCHIVE_TEACHER' then return jsonb_build_object('id',tid,'operation',operation); end if;
     raise exception 'Teacher archived' using errcode='22023';
   end if;
 end if;
 if operation='ARCHIVE_TEACHER' then
   -- The institute lock serializes archive against assignment mutation.
   if exists(select 1 from public.class_teacher_assignments a join public.institutes i on i.id=a.institute_id
    where a.institute_id=target_institute_id and a.teacher_id=tid
    and (a.effective_to is null or (a.effective_to>a.effective_from and a.effective_to>(now() at time zone i.timezone)::date))) then
     raise exception 'End current or future teacher assignments before archive' using errcode='22023'; end if;
   update public.teachers set active=false,updated_at=greatest(clock_timestamp(),old_teacher.updated_at)
   where institute_id=target_institute_id and id=tid returning * into new_teacher;
 else
   if jsonb_typeof(payload->'teacher_code') is distinct from 'string'
     or jsonb_typeof(payload->'full_name') is distinct from 'string'
     or (payload?'phone' and jsonb_typeof(payload->'phone') not in ('null','string'))
     or (payload?'email' and jsonb_typeof(payload->'email') not in ('null','string'))
     or (payload?'subjects' and jsonb_typeof(payload->'subjects') not in ('null','array')) then
     raise exception 'Invalid teacher field type' using errcode='22023'; end if;
   -- Update is full replacement: omitted optional fields clear to NULL.
   code:=upper(btrim(payload->>'teacher_code'));
   nm:=btrim(payload->>'full_name');
   if length(code) not between 1 and 50 or length(nm) not between 1 and 200
      or code ~ '[[:cntrl:]]' or nm ~ '[[:cntrl:]]' then
     raise exception 'Invalid teacher code or name' using errcode='22023'; end if;
   phone:=nullif(btrim(payload->>'phone'),'');
   if phone is not null then
     if length(phone)>64 or phone !~ '^[+0-9 ().-]+$' then raise exception 'Invalid phone format' using errcode='22023'; end if;
     phone:=regexp_replace(phone,'[ ().-]','','g');
     if phone ~ '^0[1-9][0-9]{8}$' then phone:='+94'||substring(phone from 2);
     elsif phone ~ '^94[1-9][0-9]{8}$' then phone:='+'||phone;
     elsif phone ~ '^00[1-9][0-9]{7,14}$' then phone:='+'||substring(phone from 3);
     end if;
     if phone !~ '^\+[1-9][0-9]{7,14}$' or (phone like '+94%' and phone !~ '^\+94[1-9][0-9]{8}$') then
       raise exception 'Invalid phone format' using errcode='22023'; end if;
   end if;
   mail:=nullif(btrim(payload->>'email'),'');
   if mail is not null and (length(mail)>254 or mail !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' or mail ~ '[[:cntrl:]]') then
     raise exception 'Invalid email format' using errcode='22023'; end if;
   if jsonb_typeof(payload->'subjects')='array' then
     if jsonb_array_length(payload->'subjects')>30 or exists(select 1 from jsonb_array_elements(payload->'subjects') as x(v) where jsonb_typeof(x.v)<>'string') then
       raise exception 'Invalid subjects' using errcode='22023'; end if;
     select coalesce(array_agg(btrim(x.label) order by x.ord),array[]::text[]) into subject_list
       from jsonb_array_elements_text(payload->'subjects') with ordinality as x(label,ord);
     if not app_private.valid_teacher_subjects(subject_list) or exists(select 1 from unnest(subject_list) as x(label) where x.label ~ '[[:cntrl:]]') then
       raise exception 'Invalid subjects' using errcode='22023'; end if;
   end if;
   if operation='CREATE_TEACHER' then
     insert into public.teachers(institute_id,teacher_code,full_name,phone_e164,email,subjects)
     values(target_institute_id,code,nm,phone,mail,subject_list) returning * into new_teacher;
   else
     update public.teachers set teacher_code=code,full_name=nm,phone_e164=phone,email=mail,subjects=subject_list,
       updated_at=greatest(clock_timestamp(),old_teacher.updated_at)
     where institute_id=target_institute_id and id=tid returning * into new_teacher;
   end if;
 end if;
 -- Audit mutation identity and changed-field flags, not raw contact/name values.
 -- Audit insertion and mutation are in the same transaction.
 if operation<>'CREATE_TEACHER' then
   before_state:=jsonb_build_object('active',old_teacher.active,'has_phone',old_teacher.phone_e164 is not null,'has_email',old_teacher.email is not null);
 end if;
 after_state:=jsonb_build_object('active',new_teacher.active,'has_phone',new_teacher.phone_e164 is not null,'has_email',new_teacher.email is not null,
 'code_changed',old_teacher.teacher_code is distinct from new_teacher.teacher_code,
 'name_changed',old_teacher.full_name is distinct from new_teacher.full_name,
 'phone_changed',old_teacher.phone_e164 is distinct from new_teacher.phone_e164,
 'email_changed',old_teacher.email is distinct from new_teacher.email,
 'subjects_changed',old_teacher.subjects is distinct from new_teacher.subjects);
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,operation,'teachers',new_teacher.id,before_state,after_state);
 return jsonb_build_object('id',new_teacher.id,'operation',operation);
end $$;
revoke all on function app_private.teacher_operation(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function app_private.teacher_operation(uuid,text,jsonb) to authenticated;


-- CLS-02.8 candidate: extend existing private class RPC; apply only after review.
-- Depends on 20261209112826_cls_02_class_operations; public invoker wrapper unchanged.
-- The caller is derived from auth.uid(), never from a client-supplied actor.
create or replace function app_private.class_operation(target_institute_id uuid, operation text, payload jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 actor uuid; caller uuid:=auth.uid(); sid uuid; tz text; cid uuid; rid uuid;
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
 insert into public.session_change_history(institute_id,session_id,change_type,old_starts_at,old_ends_at,reason,changed_by_membership_id) values(target_institute_id,s.id,'CANCEL',s.starts_at,s.ends_at,reason,actor);
 after_state:=jsonb_build_object('status','CANCELLED');
 else
 if operation='RESCHEDULE_SESSION' then
 update public.sessions set status='RESCHEDULED',updated_at=now() where id=s.id;
 insert into public.session_change_history(institute_id,session_id,change_type,old_starts_at,old_ends_at,new_starts_at,new_ends_at,reason,changed_by_membership_id) values(target_institute_id,s.id,'RESCHEDULE',s.starts_at,s.ends_at,starts,ends,reason,actor);
 end if;
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name,rescheduled_from_session_id) values(target_institute_id,cid,local_day,starts,ends,venue,s.id) returning id into rid;
 select to_jsonb(x) into after_state from public.sessions x where x.id=rid;
 end if;
 end if;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,reason,before_data,after_data)
 values(target_institute_id,actor,operation,case when operation='SET_MONTHLY_FEE' then 'class_fee_settings' when operation='SET_SCHEDULE' then 'class_schedule_rules' when operation in ('CREATE_SESSION','CANCEL_SESSION','RESCHEDULE_SESSION') then 'sessions' else 'classes' end,rid,reason,before_state,after_state);
 return jsonb_build_object('id',rid,'operation',operation);
end $$;
revoke all on function app_private.class_operation(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function app_private.class_operation(uuid,text,jsonb) to authenticated;
