-- ATT-04.3: append-only correction history, original attendance and finalization immutable.
create table app_private.attendance_corrections (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null,
 attendance_id uuid not null,
 finalization_id uuid not null,
 request_id uuid not null,
 version integer not null check(version>0),
 from_status text not null check(from_status in ('PRESENT','ABSENT')),
 to_status text not null check(to_status in ('PRESENT','ABSENT')),
 reason text not null check(length(reason) between 5 and 240 and reason=btrim(reason) and reason !~ '[[:cntrl:]]'),
 corrected_by_membership_id uuid not null,
 corrected_at timestamptz not null default clock_timestamp() check(isfinite(corrected_at)),
 paid_obligation_id uuid,
 check(from_status<>to_status),
 check((to_status='PRESENT' and paid_obligation_id is not null) or (to_status='ABSENT' and paid_obligation_id is null)),
 unique(institute_id,id),
 unique(institute_id,request_id),
 unique(institute_id,attendance_id,version),
 foreign key(institute_id,attendance_id) references app_private.attendance_records(institute_id,id) on delete restrict,
 foreign key(institute_id,finalization_id) references app_private.session_finalizations(institute_id,id) on delete restrict,
 foreign key(institute_id,corrected_by_membership_id) references public.institute_memberships(institute_id,id) on delete restrict,
 foreign key(institute_id,paid_obligation_id) references public.fee_obligations(institute_id,id) on delete restrict
);
create index attendance_corrections_finalization_idx on app_private.attendance_corrections(institute_id,finalization_id);
create index attendance_corrections_actor_idx on app_private.attendance_corrections(institute_id,corrected_by_membership_id);
create index attendance_corrections_paid_idx on app_private.attendance_corrections(institute_id,paid_obligation_id);
alter table app_private.attendance_corrections enable row level security;
revoke all on app_private.attendance_corrections from public,anon,authenticated;

-- Historical paid coverage must have been settled by original closure time.
-- No card activation, fee override or retrospective grace.
create function app_private.correction_paid_obligation(i uuid,c uuid,student uuid,d date,closed_at timestamptz)
returns uuid language sql stable security invoker set search_path='' as $$
 select o.id from public.fee_obligations o join public.payment_allocations a
 on a.institute_id=o.institute_id and a.student_id=o.student_id and a.obligation_id=o.id and a.amount=o.amount
 join public.payment_transactions t on t.institute_id=a.institute_id and t.student_id=a.student_id and t.id=a.transaction_id
 where o.institute_id=i and o.class_id=c and o.student_id=student and o.amount>0
 and o.period_start<=d and o.period_end>d and coalesce(d=any(o.eligible_dates),false) and t.collected_at<=closed_at
$$;
revoke all on function app_private.correction_paid_obligation(uuid,uuid,uuid,date,timestamptz) from public,anon,authenticated;

create function app_private.guard_attendance_correction_insert() returns trigger
language plpgsql security invoker set search_path='' as $$
declare a app_private.attendance_records%rowtype; f app_private.session_finalizations%rowtype; prior app_private.attendance_corrections%rowtype; d date;
begin
 perform 1 from public.institutes i where i.id=new.institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 if not exists(select 1 from public.institute_memberships m where m.institute_id=new.institute_id and m.id=new.corrected_by_membership_id and m.status='ACTIVE'
 and (m.role='OWNER_ADMIN' or exists(select 1 from public.membership_permissions p where p.institute_id=m.institute_id and p.membership_id=m.id and p.permission_code='ATTENDANCE_RECORD'))) then
 raise exception 'Attendance permission required' using errcode='42501'; end if;
 select x.* into a from app_private.attendance_records x where x.institute_id=new.institute_id and x.id=new.attendance_id;
 select x.* into f from app_private.session_finalizations x where x.institute_id=new.institute_id and x.id=new.finalization_id;
 if a.id is null or f.id is null or f.session_id<>a.session_id or f.class_id<>a.class_id
 or not exists(select 1 from jsonb_array_elements(f.roster_manifest) x where x->>'student_id'=a.student_id::text and x->>'enrolment_id'=a.enrolment_id::text) then
 raise exception 'Protected finalized roster required' using errcode='23514',detail='CORRECTION_FINALIZED_ROSTER_REQUIRED'; end if;
 select s.session_date into d from public.sessions s where s.institute_id=a.institute_id and s.id=a.session_id and s.status='COMPLETED' and s.finalised_at=f.finalised_at;
 if not found then raise exception 'Protected finalized session required' using errcode='23514',detail='CORRECTION_FINALIZED_ROSTER_REQUIRED'; end if;
 select x.* into prior from app_private.attendance_corrections x where x.institute_id=new.institute_id and x.attendance_id=a.id order by x.version desc limit 1;
 if new.version<>coalesce(prior.version,0)+1 or new.from_status is distinct from coalesce(prior.to_status,a.status) then
 raise exception 'Correction version conflict' using errcode='23514',detail='CORRECTION_VERSION_CONFLICT'; end if;
 if new.to_status='PRESENT' and (new.paid_obligation_id is null or new.paid_obligation_id is distinct from app_private.correction_paid_obligation(a.institute_id,a.class_id,a.student_id,d,f.finalised_at)) then
 raise exception 'Paid historical coverage required' using errcode='23514',detail='CORRECTION_PAYMENT_REQUIRED'; end if;
 new.corrected_at:=clock_timestamp();
 return new;
end $$;
revoke all on function app_private.guard_attendance_correction_insert() from public,anon,authenticated;
create trigger guard_attendance_correction_insert before insert on app_private.attendance_corrections for each row execute function app_private.guard_attendance_correction_insert();
create trigger reject_attendance_correction_change before update or delete on app_private.attendance_corrections for each row execute function app_private.reject_attendance_change();
create trigger reject_attendance_correction_truncate before truncate on app_private.attendance_corrections for each statement execute function app_private.reject_attendance_change();

create function app_private.correct_session_attendance(target_institute_id uuid,target_class_id uuid,target_session_id uuid,target_attendance_id uuid,request_id uuid,expected_version integer,corrected_status text,correction_reason text)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; a app_private.attendance_records%rowtype; f app_private.session_finalizations%rowtype; prior app_private.attendance_corrections%rowtype; saved app_private.attendance_corrections%rowtype;
 current_version integer; current_status text; normalized_reason text; d date; paid uuid;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'ATTENDANCE_RECORD');
 normalized_reason:=btrim(correction_reason);
 if target_attendance_id is null or request_id is null or expected_version is null or expected_version<0 or expected_version>=2147483647
 or corrected_status is null or corrected_status not in ('PRESENT','ABSENT') or normalized_reason is null or length(normalized_reason) not between 5 and 240 or correction_reason ~ '[[:cntrl:]]' then
 raise exception 'Invalid correction request' using errcode='22023',detail='INVALID_ATTENDANCE_CORRECTION'; end if;
 select x.* into a from app_private.attendance_records x where x.institute_id=target_institute_id and x.class_id=target_class_id and x.session_id=target_session_id and x.id=target_attendance_id;
 if not found then return jsonb_build_object('status','ATTENDANCE_NOT_FOUND','created',false); end if;
 select x.* into f from app_private.session_finalizations x where x.institute_id=target_institute_id and x.class_id=target_class_id and x.session_id=target_session_id;
 if not found then return jsonb_build_object('status','SESSION_NOT_FINALIZED','created',false); end if;
 select s.session_date into d from public.sessions s where s.institute_id=target_institute_id and s.class_id=target_class_id and s.id=target_session_id and s.status='COMPLETED' and s.finalised_at=f.finalised_at;
 if not found then return jsonb_build_object('status','SESSION_NOT_FINALIZED','created',false); end if;
 select x.* into saved from app_private.attendance_corrections x where x.institute_id=target_institute_id and x.request_id=correct_session_attendance.request_id;
 if found then
 if saved.attendance_id is distinct from a.id or saved.finalization_id is distinct from f.id or saved.corrected_by_membership_id is distinct from actor or saved.version<>expected_version+1 or saved.to_status is distinct from corrected_status or saved.reason is distinct from normalized_reason then
 raise exception 'Correction request key conflict' using errcode='22023',detail='CORRECTION_REQUEST_CONFLICT'; end if;
 return jsonb_build_object('status','EXISTING','created',false,'correction',to_jsonb(saved)-'request_id');
 end if;
 select x.* into prior from app_private.attendance_corrections x where x.institute_id=target_institute_id and x.attendance_id=a.id order by x.version desc limit 1;
 current_version:=coalesce(prior.version,0); current_status:=coalesce(prior.to_status,a.status);
 if current_version<>expected_version then return jsonb_build_object('status','VERSION_CHANGED','created',false,'current_version',current_version,'current_status',current_status); end if;
 if current_status=corrected_status then return jsonb_build_object('status','NO_CHANGE','created',false,'current_version',current_version,'current_status',current_status); end if;
 if corrected_status='PRESENT' then
 paid:=app_private.correction_paid_obligation(a.institute_id,a.class_id,a.student_id,d,f.finalised_at);
 if paid is null then return jsonb_build_object('status','PAYMENT_REQUIRED','created',false); end if;
 end if;
 insert into app_private.attendance_corrections(institute_id,attendance_id,finalization_id,request_id,version,from_status,to_status,reason,corrected_by_membership_id,paid_obligation_id)
 values(target_institute_id,a.id,f.id,request_id,current_version+1,current_status,corrected_status,normalized_reason,actor,paid) returning * into saved;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,reason,before_data,after_data)
 values(target_institute_id,actor,'CORRECT_ATTENDANCE','attendance_records',a.id,normalized_reason,
 jsonb_build_object('attendance_id',a.id,'effective_status',current_status,'version',current_version),
 (to_jsonb(saved)-'request_id')||jsonb_build_object('effective_status',saved.to_status));
 return jsonb_build_object('status','CORRECTED','created',true,'correction',to_jsonb(saved)-'request_id');
end $$;
revoke all on function app_private.correct_session_attendance(uuid,uuid,uuid,uuid,uuid,integer,text,text) from public,anon,authenticated;
grant execute on function app_private.correct_session_attendance(uuid,uuid,uuid,uuid,uuid,integer,text,text) to authenticated;
create function public.correct_session_attendance(target_institute_id uuid,target_class_id uuid,target_session_id uuid,target_attendance_id uuid,request_id uuid,expected_version integer,corrected_status text,correction_reason text)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.correct_session_attendance(target_institute_id,target_class_id,target_session_id,target_attendance_id,request_id,expected_version,corrected_status,correction_reason)
$$;
revoke all on function public.correct_session_attendance(uuid,uuid,uuid,uuid,uuid,integer,text,text) from public,anon,authenticated;
grant execute on function public.correct_session_attendance(uuid,uuid,uuid,uuid,uuid,integer,text,text) to authenticated;

create function app_private.list_attendance_corrections(target_institute_id uuid,target_class_id uuid,target_session_id uuid,target_attendance_id uuid,before_version integer default null,page_size integer default 50)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare result jsonb;
begin
 perform app_private.lock_people_actor(target_institute_id,'ATTENDANCE_RECORD');
 if page_size is null or page_size not between 1 and 100 or (before_version is not null and before_version<1) then raise exception 'Invalid correction history filter' using errcode='22023',detail='INVALID_CORRECTION_HISTORY_FILTER'; end if;
 if not exists(select 1 from app_private.attendance_records a where a.institute_id=target_institute_id and a.class_id=target_class_id and a.session_id=target_session_id and a.id=target_attendance_id) then
 raise exception 'Attendance not found' using errcode='22023',detail='ATTENDANCE_NOT_FOUND'; end if;
 with selected as (select x.* from app_private.attendance_corrections x where x.institute_id=target_institute_id and x.attendance_id=target_attendance_id and (before_version is null or x.version<before_version) order by x.version desc limit (page_size+1)),
 page as (select * from selected order by version desc limit page_size)
 select jsonb_build_object('attendance_id',target_attendance_id,'items',coalesce((select jsonb_agg(to_jsonb(p)-'request_id' order by p.version desc) from page p),'[]'::jsonb),
 'has_more',(select count(*)>page_size from selected),'next_before_version',case when (select count(*)>page_size from selected) then (select min(version) from page) else null end) into result;
 return result;
end $$;
revoke all on function app_private.list_attendance_corrections(uuid,uuid,uuid,uuid,integer,integer) from public,anon,authenticated;
grant execute on function app_private.list_attendance_corrections(uuid,uuid,uuid,uuid,integer,integer) to authenticated;
create function public.list_attendance_corrections(target_institute_id uuid,target_class_id uuid,target_session_id uuid,target_attendance_id uuid,before_version integer default null,page_size integer default 50)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.list_attendance_corrections(target_institute_id,target_class_id,target_session_id,target_attendance_id,before_version,page_size)
$$;
revoke all on function public.list_attendance_corrections(uuid,uuid,uuid,uuid,integer,integer) from public,anon,authenticated;
grant execute on function public.list_attendance_corrections(uuid,uuid,uuid,uuid,integer,integer) to authenticated;

-- Effective status is separate from original recording evidence.
create or replace function app_private.get_session_attendance_register(target_institute_id uuid,target_class_id uuid,target_session_id uuid,search_text text default null,after_student_code text default null,after_student_id uuid default null,page_size integer default 50)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare sess public.sessions%rowtype; cls public.classes%rowtype; closure app_private.session_finalizations%rowtype; tz text; checked_at timestamptz; q text; result jsonb;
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
 select f.* into closure from app_private.session_finalizations f where f.institute_id=target_institute_id and f.session_id=target_session_id;
 checked_at:=clock_timestamp();
 -- Cancelled/superseded sessions have no register denominator. Historical
 -- recorded rows remain visible on held sessions even if enrolment later changes.
 with effective as (
 select e.student_id,e.id as enrolment_id from public.enrolments e
 where e.institute_id=target_institute_id and e.class_id=target_class_id
 and e.start_date<=sess.session_date and (e.end_date is null or e.end_date>sess.session_date)
 and sess.status in ('SCHEDULED','COMPLETED') and closure.id is null
 ), recorded as (
 select a.* from app_private.attendance_records a where a.institute_id=target_institute_id
 and a.class_id=target_class_id and a.session_id=target_session_id and sess.status in ('SCHEDULED','COMPLETED')
 ), roster as (
 select coalesce(e.student_id,a.student_id) as student_id,
 coalesce(a.enrolment_id,e.enrolment_id) as enrolment_id,
 (e.student_id is not null or closure.id is not null) as date_eligible,
 a.id as attendance_id,a.status as recorded_status,a.method,a.recorded_at,a.recorded_by_membership_id,a.card_id
 from effective e full join recorded a on a.student_id=e.student_id
 ), projected as materialized (
 select r.student_id,s.student_code,s.full_name as student_name,s.active as student_active,
 r.enrolment_id,r.date_eligible,coalesce(latest.to_status,r.recorded_status,'NOT_MARKED') as attendance_status,
 coalesce(r.recorded_status,'NOT_MARKED') as original_attendance_status,
 coalesce(latest.version,0) as correction_version,latest.id as latest_correction_id,
 latest.corrected_at,latest.corrected_by_membership_id,
 r.attendance_id,r.method,r.recorded_at,r.recorded_by_membership_id,r.card_id,
 o.id as obligation_id,
 case when o.id is null then 'NOT_GENERATED' when o.amount=0 then 'ZERO_FEE'
 when exists(select 1 from public.payment_allocations a join public.payment_transactions t
 on t.institute_id=a.institute_id and t.student_id=a.student_id and t.id=a.transaction_id
 where a.institute_id=o.institute_id and a.student_id=o.student_id and a.obligation_id=o.id and a.amount=o.amount)
 then 'PAID' else 'UNPAID' end as payment_status,
 coalesce(sess.session_date=any(o.eligible_dates),false) as coverage_snapshot_includes_date
 from roster r join public.students s on s.institute_id=target_institute_id and s.id=r.student_id
 left join lateral (select x.id,x.to_status,x.version,x.corrected_at,x.corrected_by_membership_id from app_private.attendance_corrections x
 where x.institute_id=target_institute_id and x.attendance_id=r.attendance_id order by x.version desc limit 1) latest on true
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
 'finalization_id',closure.id,'finalised_by_membership_id',closure.finalised_by_membership_id,'roster_frozen',closure.id is not null,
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

