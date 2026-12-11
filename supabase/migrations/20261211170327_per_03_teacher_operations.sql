-- PER-03.2 teacher management RPC candidate; review before deployment.
-- Depends on 20261211163731_per_03_teacher_schema. No table grants changed.
create function app_private.teacher_operation(target_institute_id uuid, operation text, payload jsonb)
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
   -- Assignment schema does not exist yet. PER-03.3 must add a same-lock
   -- guard against archiving teachers with current/future assignments.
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

create function public.teacher_operation(target_institute_id uuid, operation text, payload jsonb)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.teacher_operation(target_institute_id,operation,payload)
$$;
revoke all on function public.teacher_operation(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.teacher_operation(uuid,text,jsonb) to authenticated;
