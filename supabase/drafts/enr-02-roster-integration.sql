-- ENR-02.2: date-specific roster and student enrolment history.
-- All three reads use caller RLS, no broadened table grants.
create function public.class_roster(target_institute_id uuid,target_class_id uuid,as_of date default null,search_text text default '',after_code text default null,page_size integer default 50)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare d date; term text; result jsonb; class_info jsonb;
begin
 if not app_private.has_permission(target_institute_id,'ENROLMENT_MANAGE') then raise exception 'Not authorized' using errcode='42501'; end if;
 if page_size is null or page_size not between 1 and 100 or length(coalesce(search_text,''))>200 or length(coalesce(after_code,''))>50 or (as_of is not null and not isfinite(as_of)) then raise exception 'Invalid roster filter' using errcode='22023'; end if;
 select coalesce(as_of,(now() at time zone i.timezone)::date) into d from public.institutes i where i.id=target_institute_id;
 if d is null then raise exception 'Not authorized' using errcode='42501'; end if;
 select jsonb_build_object('id',c.id,'class_code',c.class_code,'name',c.name,'archived',c.archived_at is not null) into class_info from public.classes c where c.institute_id=target_institute_id and c.id=target_class_id;
 if not found then raise exception 'Class not found' using errcode='22023'; end if;
 term:=lower(btrim(coalesce(search_text,'')));
 with candidate as materialized (
  select s.student_code,jsonb_build_object('enrolment_id',e.id,'student_id',s.id,'student_code',s.student_code,'full_name',s.full_name,'student_active',s.active,'start_date',e.start_date,'end_date',e.end_date,'status',e.status) item
  from public.enrolments e join public.students s on s.institute_id=e.institute_id and s.id=e.student_id
  where e.institute_id=target_institute_id and e.class_id=target_class_id and e.start_date<=d and (e.end_date is null or e.end_date>d)
   and (after_code is null or s.student_code>after_code)
   and (term='' or strpos(lower(s.student_code),term)>0 or strpos(lower(s.full_name),term)>0)
  order by s.student_code limit page_size+1
 ), page as materialized (select * from candidate order by student_code limit page_size)
 select jsonb_build_object('class',class_info,'as_of',d,'items',coalesce((select jsonb_agg(item order by student_code) from page),'[]'::jsonb),
 'has_more',(select count(*) from candidate)>page_size,'next_after_code',case when (select count(*) from candidate)>page_size then (select max(student_code) from page) else null end) into result;
 return result;
end $$;
revoke all on function public.class_roster(uuid,uuid,date,text,text,integer) from public,anon,authenticated;
grant execute on function public.class_roster(uuid,uuid,date,text,text,integer) to authenticated;

create function public.student_enrolment_history(target_institute_id uuid,target_student_id uuid,as_of date default null,coverage_filter text default 'ALL',after_start_date date default null,after_id uuid default null,page_size integer default 50)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare d date; result jsonb; student_info jsonb;
begin
 if not app_private.has_permission(target_institute_id,'ENROLMENT_MANAGE') then raise exception 'Not authorized' using errcode='42501'; end if;
 if page_size is null or page_size not between 1 and 100 or coverage_filter is null or coverage_filter not in ('ALL','CURRENT','UPCOMING','HISTORICAL','CANCELLED') or ((after_start_date is null)<>(after_id is null)) or (as_of is not null and not isfinite(as_of)) or (after_start_date is not null and not isfinite(after_start_date)) then raise exception 'Invalid enrolment history filter or cursor' using errcode='22023'; end if;
 select coalesce(as_of,(now() at time zone i.timezone)::date) into d from public.institutes i where i.id=target_institute_id;
 if d is null then raise exception 'Not authorized' using errcode='42501'; end if;
 select jsonb_build_object('id',s.id,'student_code',s.student_code,'full_name',s.full_name,'active',s.active) into student_info from public.students s where s.institute_id=target_institute_id and s.id=target_student_id;
 if not found then raise exception 'Student not found' using errcode='22023'; end if;
 with periods as (
  select e.id,e.start_date,e.end_date,e.status,e.class_id,c.class_code,c.name class_name,c.archived_at,
   case when e.end_date=e.start_date then 'CANCELLED' when e.start_date>d then 'UPCOMING' when e.end_date<=d then 'HISTORICAL' else 'CURRENT' end coverage
  from public.enrolments e join public.classes c on c.institute_id=e.institute_id and c.id=e.class_id
  where e.institute_id=target_institute_id and e.student_id=target_student_id
 ), candidate as materialized (
  select p.start_date,p.id,jsonb_build_object('id',p.id,'class_id',p.class_id,'class_code',p.class_code,'class_name',p.class_name,'class_archived',p.archived_at is not null,'start_date',p.start_date,'end_date',p.end_date,'status',p.status,'coverage',p.coverage) item
  from periods p where (coverage_filter='ALL' or p.coverage=coverage_filter) and (after_id is null or (p.start_date,p.id)<(after_start_date,after_id))
  order by p.start_date desc,p.id desc limit page_size+1
 ), page as materialized (select * from candidate order by start_date desc,id desc limit page_size)
 select jsonb_build_object('student',student_info,'as_of',d,'items',coalesce((select jsonb_agg(item order by start_date desc,id desc) from page),'[]'::jsonb),
 'has_more',(select count(*) from candidate)>page_size,
 'next_cursor',case when (select count(*) from candidate)>page_size then (select jsonb_build_object('after_start_date',start_date,'after_id',id) from page order by start_date,id limit 1) else null end) into result;
 return result;
end $$;
revoke all on function public.student_enrolment_history(uuid,uuid,date,text,date,uuid,integer) from public,anon,authenticated;
grant execute on function public.student_enrolment_history(uuid,uuid,date,text,date,uuid,integer) to authenticated;

-- Additive student directory fields; unchanged input signature and old fields.
create or replace function public.student_directory(target_institute_id uuid,search_text text default '',status_filter text default 'ACTIVE',after_code text default null,page_size integer default 50)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare term text; result jsonb; can_recipients boolean; local_today date;
begin
 if not app_private.has_permission(target_institute_id,'ENROLMENT_MANAGE') then raise exception 'Not authorized' using errcode='42501'; end if;
 if page_size is null or page_size not between 1 and 100 or status_filter is null or status_filter not in ('ACTIVE','ARCHIVED','ALL') or length(coalesce(search_text,''))>200 or length(coalesce(after_code,''))>50 then raise exception 'Invalid directory filter or page size' using errcode='22023'; end if;
 select (now() at time zone i.timezone)::date into local_today from public.institutes i where i.id=target_institute_id;
 if local_today is null then raise exception 'Not authorized' using errcode='42501'; end if;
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
   'current_class_count',en.current_count,'upcoming_class_count',en.upcoming_count,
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
  cross join lateral (
   select count(distinct e.class_id) filter(where e.start_date<=local_today and (e.end_date is null or e.end_date>local_today)) current_count,
    count(distinct e.class_id) filter(where e.start_date>local_today and (e.end_date is null or e.end_date>e.start_date)) upcoming_count
   from public.enrolments e where e.institute_id=target_institute_id and e.student_id=p.id
  ) en
 )
 select jsonb_build_object('items',coalesce((select jsonb_agg(item order by student_code) from summaries),'[]'::jsonb),
 'has_more',(select count(*) from candidate)>page_size,
 'next_after_code',case when (select count(*) from candidate)>page_size then (select max(student_code) from page) else null end,
 'recipient_summary_authorized',can_recipients,'enrolment_as_of',local_today) into result;
 return result;
end $$;
revoke all on function public.student_directory(uuid,text,text,text,integer) from public,anon,authenticated;
grant execute on function public.student_directory(uuid,text,text,text,integer) to authenticated;
