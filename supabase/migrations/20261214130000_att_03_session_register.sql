-- ATT-03.1: authorized session register, independent attendance and payment states.
-- Read only in business terms; institute lock gives a consistent current projection.
create function app_private.get_session_attendance_register(target_institute_id uuid,target_class_id uuid,target_session_id uuid,search_text text default null,after_student_code text default null,after_student_id uuid default null,page_size integer default 50)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare sess public.sessions%rowtype; cls public.classes%rowtype; tz text; checked_at timestamptz; q text; result jsonb;
begin
 perform app_private.lock_people_actor(target_institute_id,'ATTENDANCE_RECORD');
 if page_size is null or page_size not between 1 and 100 or (after_student_code is null)<>(after_student_id is null)
 or (after_student_code is not null and (length(after_student_code) not between 1 and 50 or after_student_code ~ '[[:cntrl:]]'))
 or (search_text is not null and (length(search_text)>120 or search_text ~ '[[:cntrl:]]')) then
 raise exception 'Invalid register search, cursor or page size' using errcode='22023',detail='INVALID_REGISTER_FILTER'; end if;
 q:=nullif(lower(btrim(search_text)),'');
 select s.* into sess from public.sessions s where s.institute_id=target_institute_id and s.class_id=target_class_id and s.id=target_session_id;
 if not found then raise exception 'Session not found' using errcode='22023',detail='ATTENDANCE_SESSION_NOT_FOUND'; end if;
 select c.* into cls from public.classes c where c.institute_id=target_institute_id and c.id=target_class_id;
 select i.timezone into tz from public.institutes i where i.id=target_institute_id;
 checked_at:=clock_timestamp();
 -- Cancelled/superseded sessions have no register denominator. Historical
 -- recorded rows remain visible on held sessions even if enrolment later changes.
 with effective as (
 select e.student_id,e.id as enrolment_id from public.enrolments e
 where e.institute_id=target_institute_id and e.class_id=target_class_id
 and e.start_date<=sess.session_date and (e.end_date is null or e.end_date>sess.session_date)
 and sess.status in ('SCHEDULED','COMPLETED')
 ), recorded as (
 select a.* from app_private.attendance_records a where a.institute_id=target_institute_id
 and a.class_id=target_class_id and a.session_id=target_session_id and sess.status in ('SCHEDULED','COMPLETED')
 ), roster as (
 select coalesce(e.student_id,a.student_id) as student_id,
 coalesce(a.enrolment_id,e.enrolment_id) as enrolment_id,
 e.student_id is not null as date_eligible,
 a.id as attendance_id,a.status as recorded_status,a.method,a.recorded_at,a.recorded_by_membership_id,a.card_id
 from effective e full join recorded a on a.student_id=e.student_id
 ), projected as materialized (
 select r.student_id,s.student_code,s.full_name as student_name,s.active as student_active,
 r.enrolment_id,r.date_eligible,coalesce(r.recorded_status,'NOT_MARKED') as attendance_status,
 r.attendance_id,r.method,r.recorded_at,r.recorded_by_membership_id,r.card_id,
 o.id as obligation_id,
 case when o.id is null then 'NOT_GENERATED' when o.amount=0 then 'ZERO_FEE'
 when exists(select 1 from public.payment_allocations a join public.payment_transactions t
 on t.institute_id=a.institute_id and t.student_id=a.student_id and t.id=a.transaction_id
 where a.institute_id=o.institute_id and a.student_id=o.student_id and a.obligation_id=o.id and a.amount=o.amount)
 then 'PAID' else 'UNPAID' end as payment_status,
 coalesce(sess.session_date=any(o.eligible_dates),false) as coverage_snapshot_includes_date
 from roster r join public.students s on s.institute_id=target_institute_id and s.id=r.student_id
 left join public.fee_obligations o on o.institute_id=target_institute_id and o.class_id=target_class_id
 and o.student_id=r.student_id and o.period_start<=sess.session_date and o.period_end>sess.session_date
 ), matched as materialized (
 select * from projected p where q is null or strpos(lower(p.student_code),q)>0 or strpos(lower(p.student_name),q)>0
 ), windowed as (
 select * from matched p where after_student_code is null or (p.student_code collate "C",p.student_id)>(after_student_code collate "C",after_student_id)
 order by p.student_code collate "C",p.student_id limit (page_size+1)
 ), page as (
 select * from windowed order by student_code collate "C",student_id limit page_size
 ), totals as (
 select count(*) as roster_count,count(*) filter(where date_eligible) as date_eligible_count,
 count(*) filter(where attendance_status='PRESENT') as present_count,
 count(*) filter(where attendance_status='NOT_MARKED') as not_marked_count,
 count(*) filter(where attendance_status='ABSENT') as absent_count
 from projected
 )
 select jsonb_build_object('institute_id',target_institute_id,'class_id',target_class_id,'class_name',cls.name,
 'class_archived',cls.archived_at is not null,'session_id',sess.id,'session_date',sess.session_date,
 'starts_at',sess.starts_at,'ends_at',sess.ends_at,'session_status',sess.status,'finalised_at',sess.finalised_at,
 'timezone',tz,'checked_at',checked_at,'register_available',sess.status in ('SCHEDULED','COMPLETED'),
 'new_check_in_window_open',sess.status='SCHEDULED' and sess.finalised_at is null and cls.archived_at is null
 and sess.session_date=(checked_at at time zone tz)::date and checked_at<sess.ends_at,
 'payment_basis','CURRENT_PERIOD_SETTLEMENT','summary',(select to_jsonb(t) from totals t),
 'matched_count',(select count(*) from matched),
 'items',coalesce((select jsonb_agg(to_jsonb(p) order by p.student_code collate "C",p.student_id) from page p),'[]'::jsonb),
 'has_more',(select count(*)>page_size from windowed),
 'next_cursor',case when (select count(*)>page_size from windowed) then
 (select jsonb_build_object('after_student_code',p.student_code,'after_student_id',p.student_id) from page p order by p.student_code collate "C" desc,p.student_id desc limit 1) else null end)
 into result;
 return result;
end $$;
revoke all on function app_private.get_session_attendance_register(uuid,uuid,uuid,text,text,uuid,integer) from public,anon,authenticated;
grant execute on function app_private.get_session_attendance_register(uuid,uuid,uuid,text,text,uuid,integer) to authenticated;
create function public.get_session_attendance_register(target_institute_id uuid,target_class_id uuid,target_session_id uuid,search_text text default null,after_student_code text default null,after_student_id uuid default null,page_size integer default 50)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.get_session_attendance_register(target_institute_id,target_class_id,target_session_id,search_text,after_student_code,after_student_id,page_size)
$$;
revoke all on function public.get_session_attendance_register(uuid,uuid,uuid,text,text,uuid,integer) from public,anon,authenticated;
grant execute on function public.get_session_attendance_register(uuid,uuid,uuid,text,text,uuid,integer) to authenticated;
