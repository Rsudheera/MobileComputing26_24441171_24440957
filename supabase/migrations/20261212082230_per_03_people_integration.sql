-- PER-03.7 atomic registration and bounded student directory.
-- No new grants on data tables, no change to existing RPCs, no sending.
create function public.register_student(target_institute_id uuid,payload jsonb)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare
 student_result jsonb; guardian_result jsonb; recipient_result jsonb;
 item jsonb; g jsonb; link_payload jsonb; recipient_payload jsonb;
 sid uuid; gid uuid; guardian_ids uuid[]:=array[]::uuid[];
 recipient_ids uuid[]:=array[]::uuid[]; configured_purposes text[]:=array[]::text[];
 gi integer; p text; guardian_count integer; recipient_count integer;
begin
 if not app_private.has_permission(target_institute_id,'ENROLMENT_MANAGE') then raise exception 'Not authorized' using errcode='42501'; end if;
 if payload is null or jsonb_typeof(payload)<>'object' or octet_length(payload::text)>32000
 or jsonb_typeof(payload->'student') is distinct from 'object'
 or jsonb_typeof(payload->'guardians') is distinct from 'array'
 or jsonb_typeof(payload->'recipients') is distinct from 'array' then raise exception 'Invalid registration payload' using errcode='22023'; end if;
 if exists(select 1 from jsonb_object_keys(payload) k(key) where k.key not in ('student','guardians','recipients')) then raise exception 'Unexpected registration field' using errcode='22023'; end if;
 guardian_count:=jsonb_array_length(payload->'guardians'); recipient_count:=jsonb_array_length(payload->'recipients');
 if guardian_count not between 1 and 5 or recipient_count>4 then raise exception 'Registration requires one to five guardians and at most four recipients' using errcode='22023'; end if;
 if recipient_count>0 and not app_private.has_permission(target_institute_id,'RECIPIENT_MANAGE') then raise exception 'Recipient permission required' using errcode='42501'; end if;
 -- Existing write RPCs each authorize, validate and audit. All execute in this
 -- same PostgreSQL transaction; an exception anywhere rolls every change back.
 student_result:=public.student_operation(target_institute_id,'CREATE_STUDENT',payload->'student');
 sid:=(student_result->>'id')::uuid;
 for item in select value from jsonb_array_elements(payload->'guardians') loop
  if jsonb_typeof(item)<>'object' or ((item?'guardian_id')=(item?'guardian')) then raise exception 'Provide exactly one guardian ID or new guardian object' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(item) k(key) where k.key not in ('guardian_id','guardian','relationship_label','is_primary')) then raise exception 'Unexpected guardian registration field' using errcode='22023'; end if;
  if item?'guardian' then
   if jsonb_typeof(item->'guardian')<>'object' then raise exception 'Invalid new guardian' using errcode='22023'; end if;
   guardian_result:=public.guardian_operation(target_institute_id,'CREATE_GUARDIAN',item->'guardian');
   gid:=(guardian_result->>'id')::uuid;
  else
   if jsonb_typeof(item->'guardian_id') is distinct from 'string' then raise exception 'Invalid guardian ID' using errcode='22023'; end if;
   begin gid:=(item->>'guardian_id')::uuid; exception when invalid_text_representation then raise exception 'Invalid guardian ID' using errcode='22023'; end;
  end if;
  if gid=any(guardian_ids) then raise exception 'Duplicate guardian selection' using errcode='22023'; end if;
  -- Read via existing guardian RLS, not an elevated projection.
  if not exists(select 1 from public.guardians x where x.institute_id=target_institute_id and x.id=gid and x.active) then raise exception 'Active guardian not found' using errcode='22023'; end if;
  link_payload:=jsonb_build_object('student_id',sid,'guardian_id',gid);
  if item?'relationship_label' then link_payload:=link_payload||jsonb_build_object('relationship_label',item->'relationship_label'); end if;
  if item?'is_primary' then link_payload:=link_payload||jsonb_build_object('is_primary',item->'is_primary'); end if;
  perform public.guardian_operation(target_institute_id,'LINK_GUARDIAN',link_payload);
  guardian_ids:=array_append(guardian_ids,gid);
 end loop;
 if not exists(select 1 from public.guardians x where x.institute_id=target_institute_id and x.id=any(guardian_ids) and x.phone_e164 is not null) then raise exception 'At least one guardian phone is required for registration' using errcode='22023'; end if;
 for item in select value from jsonb_array_elements(payload->'recipients') loop
  if jsonb_typeof(item)<>'object' then raise exception 'Invalid registration recipient' using errcode='22023'; end if;
  if exists(select 1 from jsonb_object_keys(item) k(key) where k.key not in ('purpose','recipient_type','channel','permission_status','contact_verified','guardian_index')) then raise exception 'Unexpected recipient registration field' using errcode='22023'; end if;
  p:=item->>'purpose';
  if p is null or p=any(configured_purposes) then raise exception 'One selection per recipient purpose' using errcode='22023'; end if;
  recipient_payload:=(item-'guardian_index')||jsonb_build_object('student_id',sid);
  if item->>'recipient_type'='GUARDIAN' then
   if jsonb_typeof(item->'guardian_index') is distinct from 'number' or (item->>'guardian_index') !~ '^[0-4]$' then raise exception 'Invalid guardian index' using errcode='22023'; end if;
   gi:=(item->>'guardian_index')::integer;
   if gi>=guardian_count then raise exception 'Guardian index out of range' using errcode='22023'; end if;
   recipient_payload:=recipient_payload||jsonb_build_object('guardian_id',guardian_ids[gi+1]);
  elsif item?'guardian_index' then raise exception 'Student recipient must omit guardian index' using errcode='22023';
  end if;
  recipient_result:=public.recipient_operation(target_institute_id,'UPSERT_NOTIFICATION_RECIPIENT',recipient_payload);
  recipient_ids:=array_append(recipient_ids,(recipient_result->>'id')::uuid);
  configured_purposes:=array_append(configured_purposes,p);
 end loop;
 return jsonb_build_object('id',sid,'operation','REGISTER_STUDENT','guardian_ids',to_jsonb(guardian_ids),'recipient_ids',to_jsonb(recipient_ids),
  'duplicate_warning',student_result->'duplicate_warning','configured_purposes',to_jsonb(configured_purposes),
  'missing_purposes',to_jsonb(array(select x from unnest(array['PAYMENT','ATTENDANCE','CLASS_CHANGE','CARD']) u(x) where not(x=any(configured_purposes)))));
end $$;
revoke all on function public.register_student(uuid,jsonb) from public,anon,authenticated;
grant execute on function public.register_student(uuid,jsonb) to authenticated;

-- Directory uses the calling user's RLS on every relation. No elevated
-- read privileges or recipient contact evidence exposed to enrolment-only staff.
create function public.student_directory(target_institute_id uuid,search_text text default '',status_filter text default 'ACTIVE',after_code text default null,page_size integer default 50)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare term text; result jsonb; can_recipients boolean;
begin
 if not app_private.has_permission(target_institute_id,'ENROLMENT_MANAGE') then raise exception 'Not authorized' using errcode='42501'; end if;
 if page_size is null or page_size not between 1 and 100 or status_filter is null or status_filter not in ('ACTIVE','ARCHIVED','ALL') or length(coalesce(search_text,''))>200 or length(coalesce(after_code,''))>50 then raise exception 'Invalid directory filter or page size' using errcode='22023'; end if;
 term:=lower(btrim(coalesce(search_text,'')));
 can_recipients:=app_private.has_permission(target_institute_id,'RECIPIENT_MANAGE');
 with candidate as materialized (
  select s.* from public.students s where s.institute_id=target_institute_id
   and (status_filter='ALL' or (status_filter='ACTIVE' and s.active) or (status_filter='ARCHIVED' and not s.active))
   and (after_code is null or s.student_code>after_code)
   and (term='' or strpos(lower(s.student_code),term)>0 or strpos(lower(s.full_name),term)>0 or strpos(coalesce(s.phone_e164,''),term)>0)
  order by s.student_code limit page_size+1
 ), page as materialized (select * from candidate order by student_code limit page_size),
 summaries as (
  select p.student_code,jsonb_build_object('id',p.id,'student_code',p.student_code,'full_name',p.full_name,'phone_e164',p.phone_e164,'email',p.email,'active',p.active,
   'duplicate_warning',jsonb_build_object('possible_duplicate',d.n>0,'matching_count',d.n,'name_match',d.name_match,'phone_match',d.phone_match,'email_match',d.email_match),
   'active_guardian_count',g.n,'primary_guardian',g.primary_guardian,
   'configured_purposes',case when can_recipients then coalesce(rc.purposes,'[]'::jsonb) else null end) as item
  from page p
  cross join lateral (
   select count(*) n,coalesce(bool_or(lower(x.full_name)=lower(p.full_name)),false) name_match,
    coalesce(bool_or(p.phone_e164 is not null and x.phone_e164=p.phone_e164),false) phone_match,
    coalesce(bool_or(p.email is not null and lower(x.email)=lower(p.email)),false) email_match
   from public.students x where x.institute_id=target_institute_id and x.id<>p.id
   and (lower(x.full_name)=lower(p.full_name) or (p.phone_e164 is not null and x.phone_e164=p.phone_e164) or (p.email is not null and lower(x.email)=lower(p.email)))
  ) d
  cross join lateral (
   select count(*) n,(jsonb_agg(jsonb_build_object('id',gg.id,'full_name',gg.full_name)) filter(where l.is_primary))->0 primary_guardian
   from public.student_guardians l join public.guardians gg on gg.institute_id=l.institute_id and gg.id=l.guardian_id
   where l.institute_id=target_institute_id and l.student_id=p.id and l.active and gg.active
  ) g
  cross join lateral (
   select jsonb_agg(x.purpose order by x.purpose) purposes from public.student_notification_recipients x
   where can_recipients and x.institute_id=target_institute_id and x.student_id=p.id and x.active
  ) rc
 )
 select jsonb_build_object('items',coalesce((select jsonb_agg(item order by student_code) from summaries),'[]'::jsonb),
 'has_more',(select count(*) from candidate)>page_size,
 'next_after_code',case when (select count(*) from candidate)>page_size then (select max(student_code) from page) else null end,
 'recipient_summary_authorized',can_recipients) into result;
 return result;
end $$;
revoke all on function public.student_directory(uuid,text,text,text,integer) from public,anon,authenticated;
grant execute on function public.student_directory(uuid,text,text,text,integer) to authenticated;
