-- PER-03.6 reviewed candidate: guardian links and recipient configuration only.
create table public.guardians (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null references public.institutes(id) on delete restrict,
 full_name text not null check(length(full_name) between 1 and 200 and full_name=btrim(full_name) and full_name !~ '[[:cntrl:]]'),
 phone_e164 text check(phone_e164 is null or (phone_e164 ~ '^\+[1-9][0-9]{7,14}$' and (phone_e164 not like '+94%' or phone_e164 ~ '^\+94[1-9][0-9]{8}$'))),
 email text check(email is null or (length(email)<=254 and email=btrim(email) and email ~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' and email !~ '[[:cntrl:]]')),
 active boolean not null default true,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(institute_id,id),check(updated_at>=created_at)
);
create index guardians_tenant_phone_idx on public.guardians(institute_id,phone_e164);
create table public.student_guardians (
 institute_id uuid not null,
 student_id uuid not null,
 guardian_id uuid not null,
 relationship_label text check(relationship_label is null or (length(relationship_label) between 1 and 100 and relationship_label=btrim(relationship_label) and relationship_label !~ '[[:cntrl:]]')),
 is_primary boolean not null default false,
 active boolean not null default true,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 primary key(student_id,guardian_id),
 unique(institute_id,student_id,guardian_id),
 foreign key(institute_id,student_id) references public.students(institute_id,id) on delete restrict,
 foreign key(institute_id,guardian_id) references public.guardians(institute_id,id) on delete restrict,
 check(active or not is_primary),check(updated_at>=created_at)
);
create unique index student_guardians_one_primary_idx on public.student_guardians(institute_id,student_id) where active and is_primary;
create index student_guardians_guardian_idx on public.student_guardians(institute_id,guardian_id,student_id);
create table public.student_notification_recipients (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null,
 student_id uuid not null,
 purpose text not null check(purpose in ('PAYMENT','ATTENDANCE','CLASS_CHANGE','CARD')),
 recipient_type text not null check(recipient_type in ('STUDENT','GUARDIAN')),
 guardian_id uuid,
 channel text not null check(channel in ('SMS','EMAIL','WHATSAPP')),
 destination text not null,
 permission_status text not null check(permission_status in ('RECORDED','REVOKED','NOT_REQUIRED')),
 permission_recorded_at timestamptz,
 permission_recorded_by_membership_id uuid,
 contact_verified_at timestamptz not null,
 contact_verified_by_membership_id uuid not null,
 active boolean not null default true,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 foreign key(institute_id,student_id) references public.students(institute_id,id) on delete restrict,
 foreign key(institute_id,student_id,guardian_id) references public.student_guardians(institute_id,student_id,guardian_id) on delete restrict,
 foreign key(institute_id,permission_recorded_by_membership_id) references public.institute_memberships(institute_id,id) on delete restrict,
 foreign key(institute_id,contact_verified_by_membership_id) references public.institute_memberships(institute_id,id) on delete restrict,
 check((recipient_type='STUDENT' and guardian_id is null) or (recipient_type='GUARDIAN' and guardian_id is not null)),
 check((purpose='CARD' and channel in ('EMAIL','WHATSAPP')) or (purpose<>'CARD' and channel='SMS')),
 check((channel='EMAIL' and length(destination)<=254 and destination ~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' and destination !~ '[[:cntrl:]]') or
 (channel<>'EMAIL' and destination ~ '^\+[1-9][0-9]{7,14}$' and (destination not like '+94%' or destination ~ '^\+94[1-9][0-9]{8}$'))),
 check((permission_recorded_at is null)=(permission_recorded_by_membership_id is null)),
 check(permission_status<>'RECORDED' or permission_recorded_at is not null),
 check(not active or permission_status<>'REVOKED'),
 check(purpose<>'ATTENDANCE' or (recipient_type='GUARDIAN' and (not active or permission_status='RECORDED'))),
 check(updated_at>=created_at)
);
-- One designated active selection per purpose; superseded rows stay immutable except closure.
create unique index student_recipient_one_active_idx on public.student_notification_recipients(institute_id,student_id,purpose) where active;
create index student_recipient_guardian_idx on public.student_notification_recipients(institute_id,guardian_id) where active and guardian_id is not null;
alter table public.guardians enable row level security;
alter table public.student_guardians enable row level security;
alter table public.student_notification_recipients enable row level security;
revoke all on public.guardians,public.student_guardians,public.student_notification_recipients from public,anon,authenticated;
grant select on public.guardians,public.student_guardians,public.student_notification_recipients to authenticated;
create policy guardians_authorized_read on public.guardians for select to authenticated using(app_private.has_permission(institute_id,'ENROLMENT_MANAGE') or app_private.has_permission(institute_id,'RECIPIENT_MANAGE'));
create policy guardian_links_authorized_read on public.student_guardians for select to authenticated using(app_private.has_permission(institute_id,'ENROLMENT_MANAGE') or app_private.has_permission(institute_id,'RECIPIENT_MANAGE'));
create policy recipients_authorized_read on public.student_notification_recipients for select to authenticated using(app_private.has_permission(institute_id,'RECIPIENT_MANAGE'));

-- Private helper invoked under RPC owner context, with same tenant/member lock order.
create function app_private.lock_people_actor(target_institute uuid, required_permission text)
returns uuid language plpgsql volatile security invoker set search_path='' as $$
declare caller uuid:=auth.uid(); sid uuid; actor uuid;
begin
 if caller is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' or not app_private.has_permission(target_institute,required_permission) then raise exception 'Not authorized' using errcode='42501'; end if;
 begin sid:=(auth.jwt()->>'session_id')::uuid; exception when invalid_text_representation then raise exception 'Not authorized' using errcode='42501'; end;
 if sid is null or not exists(select 1 from auth.sessions s where s.id=sid and s.user_id=caller and (s.not_after is null or s.not_after>now()))
 or not exists(select 1 from auth.users u where u.id=caller and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now())) then raise exception 'Active session required' using errcode='42501'; end if;
 perform 1 from public.institutes i where i.id=target_institute and i.status='ACTIVE' for update;
 if not found then raise exception 'Not authorized' using errcode='42501'; end if;
 select m.id into actor from public.institute_memberships m where m.institute_id=target_institute and m.user_id=caller and m.status='ACTIVE' for update;
 if not found or not app_private.has_permission(target_institute,required_permission) then raise exception 'Not authorized' using errcode='42501'; end if;
 return actor;
end $$;
revoke all on function app_private.lock_people_actor(uuid,text) from public,anon,authenticated;

create function app_private.people_phone(raw_phone text) returns text language plpgsql immutable security invoker set search_path='' as $$
declare p text:=nullif(btrim(raw_phone),'');
begin
 if p is null then return null; end if;
 if length(p)>64 or p !~ '^[+0-9 ().-]+$' then raise exception 'Invalid phone format' using errcode='22023'; end if;
 p:=regexp_replace(p,'[ ().-]','','g');
 if p ~ '^0[1-9][0-9]{8}$' then p:='+94'||substring(p from 2);
 elsif p ~ '^94[1-9][0-9]{8}$' then p:='+'||p;
 elsif p ~ '^00[1-9][0-9]{7,14}$' then p:='+'||substring(p from 3); end if;
 if p !~ '^\+[1-9][0-9]{7,14}$' or (p like '+94%' and p !~ '^\+94[1-9][0-9]{8}$') then raise exception 'Invalid phone format' using errcode='22023'; end if;
 return p;
end $$;
revoke all on function app_private.people_phone(text) from public,anon,authenticated;

-- Contact changes cannot silently redirect existing recorded permission.
-- Resolve active recipient selections explicitly first.
create function app_private.guard_people_contact_change() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 if tg_table_name='students' then
  if exists(select 1 from public.student_notification_recipients x where x.institute_id=old.institute_id and x.student_id=old.id and x.active
   and (not new.active or (x.recipient_type='STUDENT' and ((x.channel='EMAIL' and old.email is distinct from new.email) or (x.channel<>'EMAIL' and old.phone_e164 is distinct from new.phone_e164))))) then
   raise exception 'Revoke active recipient selections before contact change or archive' using errcode='22023'; end if;
  if old.active and not new.active and exists(select 1 from public.student_guardians l where l.institute_id=old.institute_id and l.student_id=old.id and l.active) then raise exception 'Unlink active guardians before student archive' using errcode='22023'; end if;
 elsif tg_table_name='guardians' then
  if exists(select 1 from public.student_notification_recipients x where x.institute_id=old.institute_id and x.guardian_id=old.id and x.active
   and (not new.active or (x.channel='EMAIL' and old.email is distinct from new.email) or (x.channel<>'EMAIL' and old.phone_e164 is distinct from new.phone_e164))) then raise exception 'Revoke active recipient selections before guardian contact change or archive' using errcode='22023'; end if;
  if old.active and not new.active and exists(select 1 from public.student_guardians l where l.institute_id=old.institute_id and l.guardian_id=old.id and l.active) then raise exception 'Unlink active students before guardian archive' using errcode='22023'; end if;
 end if;
 return new;
end $$;
revoke all on function app_private.guard_people_contact_change() from public,anon,authenticated;
create trigger guard_student_contact_change before update of phone_e164,email,active on public.students for each row execute function app_private.guard_people_contact_change();
create trigger guard_guardian_contact_change before update of phone_e164,email,active on public.guardians for each row execute function app_private.guard_people_contact_change();

create function app_private.guardian_operation(target_institute_id uuid,operation text,payload jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid; gid uuid; sid uuid; g public.guardians%rowtype; l public.student_guardians%rowtype; nm text; phone text; mail text; label text; primary_flag boolean; allowed text[]; entity text; details jsonb; result_id uuid;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'ENROLMENT_MANAGE');
 if operation is null or operation not in ('CREATE_GUARDIAN','UPDATE_GUARDIAN','ARCHIVE_GUARDIAN','LINK_GUARDIAN','UNLINK_GUARDIAN') or payload is null or jsonb_typeof(payload)<>'object' or octet_length(payload::text)>16000 then raise exception 'Invalid guardian operation or payload' using errcode='22023'; end if;
 if operation='ARCHIVE_GUARDIAN' and not app_private.is_owner_admin(target_institute_id) then raise exception 'Not authorized' using errcode='42501'; end if;
 allowed:=case operation when 'CREATE_GUARDIAN' then array['full_name','phone','email'] when 'UPDATE_GUARDIAN' then array['guardian_id','full_name','phone','email'] when 'ARCHIVE_GUARDIAN' then array['guardian_id'] when 'LINK_GUARDIAN' then array['student_id','guardian_id','relationship_label','is_primary'] else array['student_id','guardian_id'] end;
 if exists(select 1 from jsonb_object_keys(payload) k(key) where not(k.key=any(allowed))) then raise exception 'Unexpected guardian field' using errcode='22023'; end if;
 if operation<>'CREATE_GUARDIAN' then
  if jsonb_typeof(payload->'guardian_id') is distinct from 'string' then raise exception 'Invalid guardian ID' using errcode='22023'; end if;
  begin gid:=(payload->>'guardian_id')::uuid; exception when invalid_text_representation then raise exception 'Invalid guardian ID' using errcode='22023'; end;
  select x.* into g from public.guardians x where x.institute_id=target_institute_id and x.id=gid for update;
  if not found then raise exception 'Guardian not found' using errcode='22023'; end if;
  if not g.active then
   if operation='ARCHIVE_GUARDIAN' then return jsonb_build_object('id',gid,'operation',operation); end if;
   raise exception 'Guardian archived' using errcode='22023';
  end if;
 end if;
 if operation in ('CREATE_GUARDIAN','UPDATE_GUARDIAN') then
  if jsonb_typeof(payload->'full_name') is distinct from 'string' or (payload?'phone' and jsonb_typeof(payload->'phone') not in ('null','string')) or (payload?'email' and jsonb_typeof(payload->'email') not in ('null','string')) then raise exception 'Invalid guardian field type' using errcode='22023'; end if;
  nm:=btrim(payload->>'full_name'); phone:=app_private.people_phone(payload->>'phone'); mail:=nullif(btrim(payload->>'email'),'');
  if length(nm) not between 1 and 200 or nm ~ '[[:cntrl:]]' or (mail is not null and (length(mail)>254 or mail !~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$' or mail ~ '[[:cntrl:]]')) then raise exception 'Invalid guardian contact' using errcode='22023'; end if;
  if operation='CREATE_GUARDIAN' then insert into public.guardians(institute_id,full_name,phone_e164,email) values(target_institute_id,nm,phone,mail) returning id into gid;
  else update public.guardians set full_name=nm,phone_e164=phone,email=mail,updated_at=greatest(clock_timestamp(),g.updated_at) where institute_id=target_institute_id and id=gid; end if;
  entity:='guardians'; result_id:=gid; details:=jsonb_build_object('has_phone',phone is not null,'has_email',mail is not null,'name_changed',g.full_name is distinct from nm,'phone_changed',g.phone_e164 is distinct from phone,'email_changed',g.email is distinct from mail);
 elsif operation='ARCHIVE_GUARDIAN' then
  update public.guardians set active=false,updated_at=greatest(clock_timestamp(),g.updated_at) where institute_id=target_institute_id and id=gid;
  entity:='guardians'; result_id:=gid; details:='{"active":false}';
 else
  if jsonb_typeof(payload->'student_id') is distinct from 'string' then raise exception 'Invalid student ID' using errcode='22023'; end if;
  begin sid:=(payload->>'student_id')::uuid; exception when invalid_text_representation then raise exception 'Invalid student ID' using errcode='22023'; end;
  perform 1 from public.students s where s.institute_id=target_institute_id and s.id=sid and s.active for update;
  if not found then raise exception 'Active student not found' using errcode='22023'; end if;
  select x.* into l from public.student_guardians x where x.institute_id=target_institute_id and x.student_id=sid and x.guardian_id=gid for update;
  if operation='LINK_GUARDIAN' then
   if (payload?'relationship_label' and jsonb_typeof(payload->'relationship_label') not in ('null','string')) or (payload?'is_primary' and jsonb_typeof(payload->'is_primary')<>'boolean') then raise exception 'Invalid link fields' using errcode='22023'; end if;
   label:=nullif(btrim(payload->>'relationship_label'),''); primary_flag:=coalesce((payload->>'is_primary')::boolean,false);
   if label is not null and (length(label)>100 or label ~ '[[:cntrl:]]') then raise exception 'Invalid relationship label' using errcode='22023'; end if;
   if primary_flag and exists(select 1 from public.student_guardians x where x.institute_id=target_institute_id and x.student_id=sid and x.guardian_id<>gid and x.active and x.is_primary) then raise exception 'Another primary guardian exists' using errcode='23505'; end if;
   if l.active and l.relationship_label is not distinct from label and l.is_primary=primary_flag then return jsonb_build_object('id',gid,'student_id',sid,'guardian_id',gid,'operation',operation); end if;
   insert into public.student_guardians(institute_id,student_id,guardian_id,relationship_label,is_primary)
    values(target_institute_id,sid,gid,label,primary_flag)
    on conflict(student_id,guardian_id) do update set relationship_label=excluded.relationship_label,is_primary=excluded.is_primary,active=true,updated_at=greatest(clock_timestamp(),public.student_guardians.updated_at);
   details:=jsonb_build_object('student_id',sid,'guardian_id',gid,'active',true,'is_primary',primary_flag);
  else
   if l.student_id is null then raise exception 'Guardian link not found' using errcode='22023'; end if;
   if not l.active then return jsonb_build_object('id',gid,'student_id',sid,'guardian_id',gid,'operation',operation); end if;
   if exists(select 1 from public.student_notification_recipients x where x.institute_id=target_institute_id and x.student_id=sid and x.guardian_id=gid and x.active) then raise exception 'Revoke active guardian recipients before unlink' using errcode='22023'; end if;
   update public.student_guardians set active=false,is_primary=false,updated_at=greatest(clock_timestamp(),l.updated_at) where institute_id=target_institute_id and student_id=sid and guardian_id=gid;
   details:=jsonb_build_object('student_id',sid,'guardian_id',gid,'active',false);
  end if;
  entity:='student_guardians'; result_id:=gid;
 end if;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,after_data) values(target_institute_id,actor,operation,entity,result_id,details);
 return jsonb_build_object('id',result_id,'operation',operation)||case when sid is not null then jsonb_build_object('student_id',sid,'guardian_id',gid) else '{}'::jsonb end;
end $$;
revoke all on function app_private.guardian_operation(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function app_private.guardian_operation(uuid,text,jsonb) to authenticated;
create function public.guardian_operation(target_institute_id uuid,operation text,payload jsonb)
returns jsonb language sql volatile security invoker set search_path='' as $$ select app_private.guardian_operation(target_institute_id,operation,payload) $$;
revoke all on function public.guardian_operation(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.guardian_operation(uuid,text,jsonb) to authenticated;

create function app_private.recipient_operation(target_institute_id uuid,operation text,payload jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid; sid uuid; gid uuid; rid uuid; old_r public.student_notification_recipients%rowtype; purpose_value text; kind text; ch text; perm text; dest text; allowed text[]; s public.students%rowtype; g public.guardians%rowtype;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'RECIPIENT_MANAGE');
 if operation is null or operation not in ('UPSERT_NOTIFICATION_RECIPIENT','REVOKE_NOTIFICATION_RECIPIENT') or payload is null or jsonb_typeof(payload)<>'object' or octet_length(payload::text)>16000 then raise exception 'Invalid recipient operation' using errcode='22023'; end if;
 allowed:=case when operation='UPSERT_NOTIFICATION_RECIPIENT' then array['student_id','guardian_id','purpose','recipient_type','channel','permission_status','contact_verified'] else array['recipient_id'] end;
 if exists(select 1 from jsonb_object_keys(payload) k(key) where not(k.key=any(allowed))) then raise exception 'Unexpected recipient field' using errcode='22023'; end if;
 if operation='REVOKE_NOTIFICATION_RECIPIENT' then
  if jsonb_typeof(payload->'recipient_id') is distinct from 'string' then raise exception 'Invalid recipient ID' using errcode='22023'; end if;
  begin rid:=(payload->>'recipient_id')::uuid; exception when invalid_text_representation then raise exception 'Invalid recipient ID' using errcode='22023'; end;
  select x.* into old_r from public.student_notification_recipients x where x.institute_id=target_institute_id and x.id=rid for update;
  if not found then raise exception 'Recipient not found' using errcode='22023'; end if;
  if not old_r.active then return jsonb_build_object('id',rid,'operation',operation); end if;
  update public.student_notification_recipients set active=false,permission_status='REVOKED',updated_at=greatest(clock_timestamp(),old_r.updated_at) where institute_id=target_institute_id and id=rid;
  insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,after_data)
   values(target_institute_id,actor,operation,'student_notification_recipients',rid,jsonb_build_object('active',false,'permission_status','REVOKED','purpose',old_r.purpose));
 else
  if jsonb_typeof(payload->'student_id') is distinct from 'string' or (payload?'guardian_id' and jsonb_typeof(payload->'guardian_id') not in ('null','string')) or payload->'contact_verified' is distinct from 'true'::jsonb
   or jsonb_typeof(payload->'purpose') is distinct from 'string' or jsonb_typeof(payload->'recipient_type') is distinct from 'string' or jsonb_typeof(payload->'channel') is distinct from 'string' or jsonb_typeof(payload->'permission_status') is distinct from 'string' then raise exception 'Recipient requires verified intended contact and valid fields' using errcode='22023'; end if;
  begin sid:=(payload->>'student_id')::uuid; gid:=(payload->>'guardian_id')::uuid; exception when invalid_text_representation then raise exception 'Invalid recipient identity' using errcode='22023'; end;
  purpose_value:=payload->>'purpose'; kind:=payload->>'recipient_type'; ch:=payload->>'channel'; perm:=payload->>'permission_status';
  if purpose_value not in ('PAYMENT','ATTENDANCE','CLASS_CHANGE','CARD') or kind not in ('STUDENT','GUARDIAN') or perm not in ('RECORDED','NOT_REQUIRED')
   or not ((purpose_value='CARD' and ch in ('EMAIL','WHATSAPP')) or (purpose_value<>'CARD' and ch='SMS'))
   or (kind='STUDENT' and gid is not null) or (kind='GUARDIAN' and gid is null)
   or (purpose_value='ATTENDANCE' and (kind<>'GUARDIAN' or perm<>'RECORDED')) then raise exception 'Invalid recipient selection or permission' using errcode='22023'; end if;
  select x.* into s from public.students x where x.institute_id=target_institute_id and x.id=sid and x.active for update;
  if not found then raise exception 'Active student not found' using errcode='22023'; end if;
  if kind='GUARDIAN' then
   select x.* into g from public.guardians x join public.student_guardians l on l.institute_id=x.institute_id and l.guardian_id=x.id where x.institute_id=target_institute_id and x.id=gid and x.active and l.student_id=sid and l.active for update of x,l;
   if not found then raise exception 'Active guardian link not found' using errcode='22023'; end if;
   dest:=case when ch='EMAIL' then g.email else g.phone_e164 end;
  else dest:=case when ch='EMAIL' then s.email else s.phone_e164 end; end if;
  if dest is null then raise exception 'Selected contact unavailable' using errcode='22023'; end if;
  select x.* into old_r from public.student_notification_recipients x where x.institute_id=target_institute_id and x.student_id=sid and x.purpose=purpose_value and x.active for update;
  -- Explicit upsert records a new attestation, even for identical selections.
  if found then
   update public.student_notification_recipients set active=false,updated_at=greatest(clock_timestamp(),old_r.updated_at) where institute_id=target_institute_id and id=old_r.id;
   insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,after_data)
   values(target_institute_id,actor,'SUPERSEDE_NOTIFICATION_RECIPIENT','student_notification_recipients',old_r.id,jsonb_build_object('active',false,'purpose',purpose_value));
  end if;
  insert into public.student_notification_recipients(institute_id,student_id,purpose,recipient_type,guardian_id,channel,destination,permission_status,permission_recorded_at,permission_recorded_by_membership_id,contact_verified_at,contact_verified_by_membership_id)
  values(target_institute_id,sid,purpose_value,kind,gid,ch,dest,perm,case when perm='RECORDED' then clock_timestamp() end,case when perm='RECORDED' then actor end,clock_timestamp(),actor) returning id into rid;
  insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,after_data)
  values(target_institute_id,actor,operation,'student_notification_recipients',rid,jsonb_build_object('student_id',sid,'guardian_id',gid,'purpose',purpose_value,'recipient_type',kind,'channel',ch,'permission_status',perm,'contact_verified',true,'active',true));
 end if;
 return jsonb_build_object('id',rid,'operation',operation);
end $$;
revoke all on function app_private.recipient_operation(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function app_private.recipient_operation(uuid,text,jsonb) to authenticated;
create function public.recipient_operation(target_institute_id uuid,operation text,payload jsonb)
returns jsonb language sql volatile security invoker set search_path='' as $$ select app_private.recipient_operation(target_institute_id,operation,payload) $$;
revoke all on function public.recipient_operation(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.recipient_operation(uuid,text,jsonb) to authenticated;
