-- INS-02 reviewed candidate; hosted migration only after PR approval.
-- Keep app_private outside exposed schemas. Public wrapper is SECURITY INVOKER.
create table app_private.institute_registration_requests (
 user_id uuid not null references auth.users(id) on delete restrict,
 request_id uuid not null,
 payload_hash bytea not null,
 institute_id uuid not null unique references public.institutes(id) on delete restrict,
 created_at timestamptz not null default now(),
 primary key(user_id,request_id)
);
alter table app_private.institute_registration_requests enable row level security;
revoke all on app_private.institute_registration_requests from public,anon,authenticated;

create function app_private.register_institute(
 request_id uuid, institute_name text, contact_person text, contact_email text,
 contact_phone text, institute_address text, institute_timezone text, terms_accepted boolean
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
 caller uuid := auth.uid();
 verified_email text;
 verified_at timestamptz;
 session_uuid uuid;
 nm text := btrim(institute_name);
 person text := btrim(contact_person);
 email text := lower(btrim(contact_email));
 phone text := btrim(contact_phone);
 addr text := btrim(institute_address);
 tz text := btrim(institute_timezone);
 fingerprint bytea;
 previous app_private.institute_registration_requests%rowtype;
 new_id uuid;
 new_code text;
 owner_id uuid;
begin
 if caller is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' then
   raise exception 'Not authorized' using errcode='42501';
 end if;
 begin session_uuid := (auth.jwt()->>'session_id')::uuid;
 exception when invalid_text_representation then raise exception 'Not authorized' using errcode='42501'; end;
 if session_uuid is null or not exists(select 1 from auth.sessions s where s.id=session_uuid and s.user_id=caller and (s.not_after is null or s.not_after>now())) then
   raise exception 'Active session required' using errcode='42501';
 end if;
 select lower(btrim(u.email)),u.email_confirmed_at into verified_email,verified_at from auth.users u
 where u.id=caller and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=now());
 if verified_at is null or verified_email is null or email is distinct from verified_email then
   raise exception 'Verified registration email required' using errcode='42501';
 end if;
 if request_id is null or terms_accepted is distinct from true
    or nm is null or length(nm) not between 1 and 200
    or person is null or length(person) not between 1 and 200
    or addr is null or length(addr) not between 1 and 500
    or phone is null or phone !~ '^\+[1-9][0-9]{7,14}$'
    or tz is null or length(tz)>100 or not exists(select 1 from pg_catalog.pg_timezone_names z where z.name=tz) then
   raise exception 'Invalid registration details or terms not accepted' using errcode='22023';
 end if;
 fingerprint := pg_catalog.sha256(pg_catalog.convert_to(jsonb_build_array(nm,person,email,phone,addr,tz,true)::text,'UTF8'));
 -- Serialize requests per identity; transaction lock releases on commit or rollback.
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('institute_registration:'||caller::text,0));
 select r.* into previous from app_private.institute_registration_requests r where r.user_id=caller and r.request_id=register_institute.request_id;
 if found then
   if previous.payload_hash<>fingerprint then raise exception 'Request key already used with different details' using errcode='22023'; end if;
   if not app_private.is_owner_admin(previous.institute_id) then raise exception 'Not authorized' using errcode='42501'; end if;
   select i.institute_code into new_code from public.institutes i where i.id=previous.institute_id;
   return jsonb_build_object('institute_id',previous.institute_id,'institute_code',new_code,'membership_id',app_private.current_membership_id(previous.institute_id),'status','ACTIVE');
 end if;
 new_id := gen_random_uuid();
 new_code := 'INS-'||upper(replace(new_id::text,'-',''));
 insert into public.institutes(id,institute_code,name,contact_person_name,contact_email,contact_phone,address,timezone,status,terms_accepted_at,contact_verified_at)
 values(new_id,new_code,nm,person,email,phone,addr,tz,'ACTIVE',now(),verified_at);
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at)
 values(new_id,caller,'OWNER_ADMIN','ACTIVE',now()) returning id into owner_id;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,after_data,request_id)
 values(new_id,owner_id,'INSTITUTE_REGISTER','institute',new_id,jsonb_build_object('status','ACTIVE','role','OWNER_ADMIN'),request_id::text);
 insert into app_private.institute_registration_requests(user_id,request_id,payload_hash,institute_id)
 values(caller,request_id,fingerprint,new_id);
 return jsonb_build_object('institute_id',new_id,'institute_code',new_code,'membership_id',owner_id,'status','ACTIVE');
end $$;
revoke all on function app_private.register_institute(uuid,text,text,text,text,text,text,boolean) from public,anon,authenticated;
grant execute on function app_private.register_institute(uuid,text,text,text,text,text,text,boolean) to authenticated;
create function public.register_institute(
 request_id uuid, institute_name text, contact_person text, contact_email text,
 contact_phone text, institute_address text, institute_timezone text, terms_accepted boolean
) returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.register_institute(request_id,institute_name,contact_person,contact_email,contact_phone,institute_address,institute_timezone,terms_accepted)
$$;
revoke all on function public.register_institute(uuid,text,text,text,text,text,text,boolean) from public,anon,authenticated;
grant execute on function public.register_institute(uuid,text,text,text,text,text,text,boolean) to authenticated;
-- No direct client table grants changed; no subscription or billing workflow.
