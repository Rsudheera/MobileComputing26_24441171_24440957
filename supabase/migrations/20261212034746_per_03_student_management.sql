-- PER-03.5 student records and audited operations; review before deployment.
-- Guardian links, recipient permissions and enrolments are separate slices.
create table public.students (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null references public.institutes(id) on delete restrict,
 student_code text not null check(length(student_code) between 1 and 50 and student_code=upper(btrim(student_code)) and student_code !~ '[[:cntrl:]]'),
 full_name text not null check(length(full_name) between 1 and 200 and full_name=btrim(full_name) and full_name !~ '[[:cntrl:]]'),
 phone_e164 text check(phone_e164 is null or (phone_e164 ~ '^\+[1-9][0-9]{7,14}$' and (phone_e164 not like '+94%' or phone_e164 ~ '^\+94[1-9][0-9]{8}$'))),
 email text check(email is null or (length(email)<=254 and email=btrim(email) and email ~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' and email !~ '[[:cntrl:]]')),
 active boolean not null default true,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(institute_id,student_code),unique(institute_id,id),
 check(updated_at>=created_at)
);
create index students_institute_name_idx on public.students(institute_id,full_name);
create index students_institute_name_folded_idx on public.students(institute_id,lower(full_name));
create index students_institute_phone_idx on public.students(institute_id,phone_e164) where phone_e164 is not null;
create index students_institute_email_folded_idx on public.students(institute_id,lower(email)) where email is not null;
alter table public.students enable row level security;
revoke all on public.students from public,anon,authenticated;
grant select on public.students to authenticated;
create policy students_enrolment_read on public.students for select to authenticated
 using(app_private.has_permission(institute_id,'ENROLMENT_MANAGE'));

create function app_private.student_operation(target_institute_id uuid, operation text, payload jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 caller uuid:=auth.uid(); sid uuid; actor uuid; locked_institute uuid; student_id uuid;
 old_row public.students%rowtype; new_row public.students%rowtype;
 code text; nm text; phone text; mail text; allowed_keys text[];
 duplicate_count bigint:=0; name_match boolean:=false; phone_match boolean:=false; email_match boolean:=false;
 before_state jsonb; after_state jsonb;
begin
 if caller is null or coalesce(auth.jwt()->>'is_anonymous','false')='true'
 or not app_private.has_permission(target_institute_id,'ENROLMENT_MANAGE') then raise exception 'Not authorized' using errcode='42501'; end if;
 begin sid:=(auth.jwt()->>'session_id')::uuid;
 exception when invalid_text_representation then raise exception 'Not authorized' using errcode='42501'; end;
 if sid is null or not exists(select 1 from auth.sessions s where s.id=sid and s.user_id=caller and (s.not_after is null or s.not_after>now()))
 or not exists(select 1 from auth.users u where u.id=caller and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now())) then
 raise exception 'Active session required' using errcode='42501'; end if;
 select i.id into locked_institute from public.institutes i where i.id=target_institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Not authorized' using errcode='42501'; end if;
 select m.id into actor from public.institute_memberships m where m.institute_id=target_institute_id and m.user_id=caller and m.status='ACTIVE' for update;
 if not found or not app_private.has_permission(target_institute_id,'ENROLMENT_MANAGE') then raise exception 'Not authorized' using errcode='42501'; end if;
 if operation is null or operation not in ('CREATE_STUDENT','UPDATE_STUDENT','ARCHIVE_STUDENT') or payload is null or jsonb_typeof(payload)<>'object' or octet_length(payload::text)>16000 then raise exception 'Invalid student operation or payload' using errcode='22023'; end if;
 if operation='ARCHIVE_STUDENT' and not app_private.is_owner_admin(target_institute_id) then raise exception 'Not authorized' using errcode='42501'; end if;
 allowed_keys:=case operation when 'CREATE_STUDENT' then array['student_code','full_name','phone','email']
 when 'UPDATE_STUDENT' then array['student_id','student_code','full_name','phone','email'] else array['student_id'] end;
 if exists(select 1 from jsonb_object_keys(payload) as k(key) where not(k.key=any(allowed_keys))) then raise exception 'Unexpected student payload field' using errcode='22023'; end if;
 if operation<>'CREATE_STUDENT' then
  if jsonb_typeof(payload->'student_id') is distinct from 'string' then raise exception 'Invalid student identifier' using errcode='22023'; end if;
  begin student_id:=(payload->>'student_id')::uuid;
  exception when invalid_text_representation then raise exception 'Invalid student identifier' using errcode='22023'; end;
  select s.* into old_row from public.students s where s.institute_id=target_institute_id and s.id=student_id for update;
  if not found then raise exception 'Student not found' using errcode='22023'; end if;
  if not old_row.active then
   if operation='ARCHIVE_STUDENT' then return jsonb_build_object('id',student_id,'operation',operation); end if;
   raise exception 'Student archived' using errcode='22023';
  end if;
 end if;
 if operation='ARCHIVE_STUDENT' then
  -- PER-03.6 / enrolment slice must extend this guard to resolve active
  -- recipient links and current/future enrolments before archive.
  update public.students set active=false,updated_at=greatest(clock_timestamp(),old_row.updated_at)
   where institute_id=target_institute_id and id=student_id returning * into new_row;
 else
  if jsonb_typeof(payload->'student_code') is distinct from 'string' or jsonb_typeof(payload->'full_name') is distinct from 'string'
   or (payload?'phone' and jsonb_typeof(payload->'phone') not in ('null','string'))
   or (payload?'email' and jsonb_typeof(payload->'email') not in ('null','string')) then raise exception 'Invalid student field type' using errcode='22023'; end if;
  code:=upper(btrim(payload->>'student_code')); nm:=btrim(payload->>'full_name');
  if length(code) not between 1 and 50 or length(nm) not between 1 and 200 or code ~ '[[:cntrl:]]' or nm ~ '[[:cntrl:]]' then raise exception 'Invalid student code or name' using errcode='22023'; end if;
  phone:=nullif(btrim(payload->>'phone'),'');
  if phone is not null then
   if length(phone)>64 or phone !~ '^[+0-9 ().-]+$' then raise exception 'Invalid phone format' using errcode='22023'; end if;
   phone:=regexp_replace(phone,'[ ().-]','','g');
   if phone ~ '^0[1-9][0-9]{8}$' then phone:='+94'||substring(phone from 2);
   elsif phone ~ '^94[1-9][0-9]{8}$' then phone:='+'||phone;
   elsif phone ~ '^00[1-9][0-9]{7,14}$' then phone:='+'||substring(phone from 3); end if;
   if phone !~ '^\+[1-9][0-9]{7,14}$' or (phone like '+94%' and phone !~ '^\+94[1-9][0-9]{8}$') then raise exception 'Invalid phone format' using errcode='22023'; end if;
  end if;
  mail:=nullif(btrim(payload->>'email'),'');
  if mail is not null and (length(mail)>254 or mail !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' or mail ~ '[[:cntrl:]]') then raise exception 'Invalid email format' using errcode='22023'; end if;
  -- Advisory only: exact case-folded name/email or normalized phone. Include
  -- archived rows, exclude self, scope to tenant. No raw matches/IDs returned.
  select count(*),coalesce(bool_or(lower(s.full_name)=lower(nm)),false),
    coalesce(bool_or(phone is not null and s.phone_e164=phone),false),
    coalesce(bool_or(mail is not null and lower(s.email)=lower(mail)),false)
  into duplicate_count,name_match,phone_match,email_match
  from public.students s where s.institute_id=target_institute_id and (student_id is null or s.id<>student_id)
   and (lower(s.full_name)=lower(nm) or (phone is not null and s.phone_e164=phone) or (mail is not null and lower(s.email)=lower(mail)));
  if operation='CREATE_STUDENT' then
   insert into public.students(institute_id,student_code,full_name,phone_e164,email)
   values(target_institute_id,code,nm,phone,mail) returning * into new_row;
  else
   update public.students set student_code=code,full_name=nm,phone_e164=phone,email=mail,updated_at=greatest(clock_timestamp(),old_row.updated_at)
   where institute_id=target_institute_id and id=student_id returning * into new_row;
  end if;
 end if;
 if operation<>'CREATE_STUDENT' then
  before_state:=jsonb_build_object('active',old_row.active,'has_phone',old_row.phone_e164 is not null,'has_email',old_row.email is not null);
 end if;
 after_state:=jsonb_build_object('active',new_row.active,'has_phone',new_row.phone_e164 is not null,'has_email',new_row.email is not null,
  'code_changed',old_row.student_code is distinct from new_row.student_code,'name_changed',old_row.full_name is distinct from new_row.full_name,
  'phone_changed',old_row.phone_e164 is distinct from new_row.phone_e164,'email_changed',old_row.email is distinct from new_row.email);
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,operation,'students',new_row.id,before_state,after_state);
 if operation='ARCHIVE_STUDENT' then return jsonb_build_object('id',new_row.id,'operation',operation); end if;
 return jsonb_build_object('id',new_row.id,'operation',operation,'duplicate_warning',jsonb_build_object('possible_duplicate',duplicate_count>0,'matching_count',duplicate_count,'name_match',name_match,'phone_match',phone_match,'email_match',email_match));
end $$;
revoke all on function app_private.student_operation(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function app_private.student_operation(uuid,text,jsonb) to authenticated;
create function public.student_operation(target_institute_id uuid,operation text,payload jsonb)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.student_operation(target_institute_id,operation,payload)
$$;
revoke all on function public.student_operation(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.student_operation(uuid,text,jsonb) to authenticated;
