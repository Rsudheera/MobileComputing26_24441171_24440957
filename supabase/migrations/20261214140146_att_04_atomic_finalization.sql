-- ATT-04.2: exact reviewed roster, explicit held-session confirmation, atomic closure.
-- No existing closure rows in reviewed development; do not silently backfill.
alter table app_private.session_finalizations
 add column roster_manifest jsonb not null check(jsonb_typeof(roster_manifest)='array'),
 add column confirmation_token text not null check(confirmation_token ~ '^[0-9a-f]{64}$');

-- Internal canonical roster: date-effective enrolments and existing Present.
create function app_private.finalization_manifest(i uuid,c uuid,s uuid,d date)
returns jsonb language sql stable security invoker set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('student_id',e.student_id,'enrolment_id',e.id,
 'student_code',st.student_code,'student_name',st.full_name,'attendance_id',a.id,
 'attendance_status',coalesce(a.status,'NOT_MARKED')) order by e.student_id),'[]'::jsonb)
 from public.enrolments e join public.students st on st.institute_id=e.institute_id and st.id=e.student_id
 left join app_private.attendance_records a on a.institute_id=e.institute_id and a.session_id=s and a.student_id=e.student_id
 where e.institute_id=i and e.class_id=c and e.start_date<=d and (e.end_date is null or e.end_date>d)
$$;
create function app_private.finalization_roster_conflict(i uuid,c uuid,s uuid,d date)
returns boolean language sql stable security invoker set search_path='' as $$
 select exists(select 1 from app_private.attendance_records a
 where a.institute_id=i and a.session_id=s and
 (a.status<>'PRESENT' or a.class_id<>c or not exists(select 1 from public.enrolments e where e.institute_id=i
 and e.class_id=c and e.student_id=a.student_id and e.id=a.enrolment_id and e.start_date<=d and (e.end_date is null or e.end_date>d))))
$$;
revoke all on function app_private.finalization_manifest(uuid,uuid,uuid,date),app_private.finalization_roster_conflict(uuid,uuid,uuid,date) from public,anon,authenticated;
create or replace function app_private.guard_finalization_insert() returns trigger
language plpgsql security invoker set search_path='' as $$
declare sess public.sessions%rowtype;
begin
 perform 1 from public.institutes i where i.id=new.institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 if not exists(select 1 from public.institute_memberships m where m.institute_id=new.institute_id
 and m.id=new.finalised_by_membership_id and m.status='ACTIVE' and
 (m.role='OWNER_ADMIN' or exists(select 1 from public.membership_permissions p where p.institute_id=m.institute_id and p.membership_id=m.id and p.permission_code='ATTENDANCE_RECORD'))) then
 raise exception 'Attendance permission required' using errcode='42501'; end if;
 select s.* into sess from public.sessions s where s.institute_id=new.institute_id and s.class_id=new.class_id and s.id=new.session_id;
 if not found or sess.status<>'COMPLETED' or sess.finalised_at is null or sess.finalised_at is distinct from new.finalised_at
 or sess.ends_at>new.finalised_at or new.finalised_at>clock_timestamp() then
 raise exception 'Held session finalization required' using errcode='23514',detail='ATTENDANCE_FINALIZATION_REQUIRED'; end if;
 if new.roster_manifest is distinct from app_private.finalization_manifest(new.institute_id,new.class_id,new.session_id,sess.session_date)
 or app_private.finalization_roster_conflict(new.institute_id,new.class_id,new.session_id,sess.session_date) then
 raise exception 'Finalization roster changed' using errcode='23514',detail='FINALIZATION_ROSTER_CHANGED'; end if;
 return new;
end $$;

create or replace function app_private.guard_attendance_insert() returns trigger
language plpgsql security invoker set search_path='' as $$
declare sess public.sessions%rowtype; card app_private.class_card_tokens%rowtype;
 o public.fee_obligations%rowtype; f app_private.session_finalizations%rowtype; tz text; checked_at timestamptz;
begin
 select i.timezone into tz from public.institutes i where i.id=new.institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 checked_at:=clock_timestamp();
 if not exists(select 1 from public.institute_memberships m where m.institute_id=new.institute_id
 and m.id=new.recorded_by_membership_id and m.status='ACTIVE' and
 (m.role='OWNER_ADMIN' or exists(select 1 from public.membership_permissions p where p.institute_id=m.institute_id and p.membership_id=m.id and p.permission_code='ATTENDANCE_RECORD'))) then
 raise exception 'Attendance permission required' using errcode='42501'; end if;
 select s.* into sess from public.sessions s where s.institute_id=new.institute_id and s.class_id=new.class_id and s.id=new.session_id;
 if new.method='FINALIZATION' then
   if not found or sess.status<>'COMPLETED' or sess.finalised_at is null or sess.ends_at>checked_at then
     raise exception 'Held session finalization required' using errcode='23514',detail='ATTENDANCE_FINALIZATION_REQUIRED';
   end if;
   select x.* into f from app_private.session_finalizations x
   where x.institute_id=new.institute_id and x.class_id=new.class_id and x.session_id=new.session_id
     and x.finalised_at=sess.finalised_at and x.finalised_by_membership_id=new.recorded_by_membership_id;
   if not found then
     raise exception 'Matching finalization required' using errcode='23514',detail='ATTENDANCE_FINALIZATION_REQUIRED';
   end if;
   if not exists(select 1 from public.enrolments e where e.institute_id=new.institute_id and e.id=new.enrolment_id
     and e.student_id=new.student_id and e.class_id=new.class_id
     and e.start_date<=sess.session_date and (e.end_date is null or e.end_date>sess.session_date)) then
     raise exception 'Invalid historical enrolment' using errcode='23514',detail='ATTENDANCE_ENROLMENT_INACTIVE';
   end if;
   if not exists(select 1 from jsonb_array_elements(f.roster_manifest) x
     where x->>'student_id'=new.student_id::text and x->>'enrolment_id'=new.enrolment_id::text and x->>'attendance_status'='NOT_MARKED') then
     raise exception 'Student not in confirmed absence roster' using errcode='23514',detail='FINALIZATION_ROSTER_CHANGED';
   end if;
   -- Absence is not a payment decision. Row constraints require no card/obligation.
   new.recorded_at:=f.finalised_at;
   return new;
 end if;
 if not found or sess.status not in ('SCHEDULED','COMPLETED') or sess.finalised_at is not null then
 raise exception 'Session is not open' using errcode='23514',detail='ATTENDANCE_SESSION_NOT_OPEN'; end if;
 if not exists(select 1 from public.classes c where c.institute_id=new.institute_id and c.id=new.class_id and c.archived_at is null)
 or not exists(select 1 from public.students s where s.institute_id=new.institute_id and s.id=new.student_id and s.active)
 or not exists(select 1 from public.enrolments e where e.institute_id=new.institute_id and e.id=new.enrolment_id and e.student_id=new.student_id and e.class_id=new.class_id
 and e.start_date<=sess.session_date and (e.end_date is null or e.end_date>sess.session_date)) then
 raise exception 'Invalid attendance enrolment' using errcode='23514',detail='ATTENDANCE_ENROLMENT_INACTIVE'; end if;
 select x.* into o from public.fee_obligations x where x.institute_id=new.institute_id and x.id=new.obligation_id and x.student_id=new.student_id and x.class_id=new.class_id;
 if not found or sess.session_date<o.period_start or sess.session_date>=o.period_end or not coalesce(sess.session_date=any(o.eligible_dates),false) then
 raise exception 'Invalid attendance coverage' using errcode='23514',detail='ATTENDANCE_OUTSIDE_COVERAGE'; end if;
 if new.method in ('QR_SCAN','TOKEN_INPUT') then
 select c.* into card from app_private.class_card_tokens c where c.institute_id=new.institute_id and c.obligation_id=new.obligation_id and c.id=new.card_id;
 if not found or app_private.class_card_status(card,(checked_at at time zone tz)::date,o.period_end)<>'ACTIVE' then
 raise exception 'Card is not active' using errcode='23514',detail='ATTENDANCE_CARD_INACTIVE'; end if;
 end if;
 if not exists(select 1 from public.payment_allocations a join public.payment_transactions t on t.institute_id=a.institute_id and t.student_id=a.student_id and t.id=a.transaction_id
 where a.institute_id=new.institute_id and a.obligation_id=o.id and a.student_id=o.student_id and o.amount>0 and a.amount=o.amount) then
 raise exception 'Full settlement required' using errcode='23514',detail='ATTENDANCE_PAYMENT_REQUIRED'; end if;
 -- Trusted server clock; do not accept a caller-supplied timestamp. Actual
 -- check-in window is a separate policy enforced by the future writer.
 new.recorded_at:=checked_at;
 return new;
end $$;



-- Verify the complete confirmed roster is materialized at commit, including empty sessions.
create function app_private.verify_finalized_roster() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if (select count(*) from app_private.attendance_records a where a.institute_id=new.institute_id and a.session_id=new.session_id)<>jsonb_array_length(new.roster_manifest)
 or exists(select 1 from jsonb_array_elements(new.roster_manifest) x
 where not exists(select 1 from app_private.attendance_records a where a.institute_id=new.institute_id and a.class_id=new.class_id and a.session_id=new.session_id
 and a.student_id=(x->>'student_id')::uuid and a.enrolment_id=(x->>'enrolment_id')::uuid and
 ((x->>'attendance_status'='PRESENT' and a.status='PRESENT' and a.id=(x->>'attendance_id')::uuid)
 or (x->>'attendance_status'='NOT_MARKED' and a.status='ABSENT' and a.method='FINALIZATION' and a.recorded_at=new.finalised_at and a.recorded_by_membership_id=new.finalised_by_membership_id)))) then
 raise exception 'Incomplete finalized register' using errcode='23514',detail='FINALIZATION_ROSTER_INCOMPLETE';
 end if;
 return null;
end $$;
revoke all on function app_private.verify_finalized_roster() from public,anon,authenticated;
create constraint trigger verify_finalized_roster after insert on app_private.session_finalizations deferrable initially deferred
 for each row execute function app_private.verify_finalized_roster();

create function app_private.finalization_result(f app_private.session_finalizations,outcome text)
returns jsonb language sql stable security invoker set search_path='' as $$
 select jsonb_build_object('status',outcome,'finalized',true,'created',outcome='FINALIZED',
 'institute_id',f.institute_id,'class_id',f.class_id,'session_id',f.session_id,
 'finalization_id',f.id,'finalised_at',f.finalised_at,'finalised_by_membership_id',f.finalised_by_membership_id,
 'summary',jsonb_build_object('roster_count',jsonb_array_length(f.roster_manifest),
 'present_count',(select count(*) from jsonb_array_elements(f.roster_manifest) x where x->>'attendance_status'='PRESENT'),
 'absent_count',(select count(*) from jsonb_array_elements(f.roster_manifest) x where x->>'attendance_status'='NOT_MARKED'),
 'not_marked_count',0))
$$;
revoke all on function app_private.finalization_result(app_private.session_finalizations,text) from public,anon,authenticated;

-- Called only after lock_people_actor. Token is a deterministic freshness
-- fingerprint, not a secret or substitute for authorization.
create function app_private.evaluate_session_finalization(i uuid,c uuid,s uuid)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare sess public.sessions%rowtype; f app_private.session_finalizations%rowtype; manifest jsonb; token text; present_count integer; unmarked_count integer;
begin
 select x.* into sess from public.sessions x where x.institute_id=i and x.class_id=c and x.id=s;
 if not found then return jsonb_build_object('status','INVALID_SESSION','finalized',false,'created',false); end if;
 select x.* into f from app_private.session_finalizations x where x.institute_id=i and x.session_id=s;
 if found then return app_private.finalization_result(f,'ALREADY_FINALIZED'); end if;
 if sess.status not in ('SCHEDULED','COMPLETED') then return jsonb_build_object('status','SESSION_NOT_HELD','finalized',false,'created',false); end if;
 if sess.finalised_at is not null then return jsonb_build_object('status','LEGACY_FINALIZATION_UNSUPPORTED','finalized',false,'created',false); end if;
 if sess.ends_at>clock_timestamp() then return jsonb_build_object('status','SESSION_NOT_ENDED','finalized',false,'created',false); end if;
 if app_private.finalization_roster_conflict(i,c,s,sess.session_date) then
 return jsonb_build_object('status','ROSTER_REVIEW_REQUIRED','finalized',false,'created',false); end if;
 manifest:=app_private.finalization_manifest(i,c,s,sess.session_date);
 token:=encode(sha256(convert_to(jsonb_build_object('institute_id',i,'class_id',c,'session_id',s,
 'session_date',sess.session_date,'starts_epoch',extract(epoch from sess.starts_at),'ends_epoch',extract(epoch from sess.ends_at),
 'session_status',sess.status,'roster',manifest)::text,'UTF8')),'hex');
 select count(*) filter(where x->>'attendance_status'='PRESENT'),count(*) filter(where x->>'attendance_status'='NOT_MARKED')
 into present_count,unmarked_count from jsonb_array_elements(manifest) x;
 return jsonb_build_object('status','PREVIEW','binding',false,'finalized',false,'created',false,
 'institute_id',i,'class_id',c,'session_id',s,'session_date',sess.session_date,'starts_at',sess.starts_at,'ends_at',sess.ends_at,
 'confirmation_token',token,'roster',manifest,
 'summary',jsonb_build_object('roster_count',jsonb_array_length(manifest),'present_count',present_count,'not_marked_count',unmarked_count,'absent_count',0));
end $$;
revoke all on function app_private.evaluate_session_finalization(uuid,uuid,uuid) from public,anon,authenticated;
create function app_private.preview_session_finalization(target_institute_id uuid,target_class_id uuid,target_session_id uuid)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
begin
 perform app_private.lock_people_actor(target_institute_id,'ATTENDANCE_RECORD');
 return app_private.evaluate_session_finalization(target_institute_id,target_class_id,target_session_id);
end $$;
create function app_private.finalize_session_attendance(target_institute_id uuid,target_class_id uuid,target_session_id uuid,confirmed_preview_token text,held_session_confirmed boolean)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; p jsonb; stamp timestamptz; f app_private.session_finalizations%rowtype; a app_private.attendance_records%rowtype; before_session jsonb;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'ATTENDANCE_RECORD');
 if held_session_confirmed is distinct from true or confirmed_preview_token is null or confirmed_preview_token !~ '^[0-9a-f]{64}$' then
 raise exception 'Explicit held-session confirmation and preview required' using errcode='22023',detail='FINALIZATION_CONFIRMATION_REQUIRED'; end if;
 p:=app_private.evaluate_session_finalization(target_institute_id,target_class_id,target_session_id);
 if p->>'status'<>'PREVIEW' then return p; end if;
 if p->>'confirmation_token' is distinct from confirmed_preview_token then
 return jsonb_build_object('status','PREVIEW_CHANGED','finalized',false,'created',false); end if;
 select to_jsonb(s) into before_session from public.sessions s where s.institute_id=target_institute_id and s.id=target_session_id;
 stamp:=clock_timestamp();
 update public.sessions set status='COMPLETED',finalised_at=stamp,updated_at=stamp
 where institute_id=target_institute_id and class_id=target_class_id and id=target_session_id;
 insert into app_private.session_finalizations(institute_id,class_id,session_id,finalised_by_membership_id,finalised_at,roster_manifest,confirmation_token)
 values(target_institute_id,target_class_id,target_session_id,actor,stamp,p->'roster',confirmed_preview_token) returning * into f;
 for a in
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,status,method,recorded_by_membership_id)
 select target_institute_id,target_class_id,target_session_id,(x->>'student_id')::uuid,(x->>'enrolment_id')::uuid,'ABSENT','FINALIZATION',actor
 from jsonb_array_elements(f.roster_manifest) x where x->>'attendance_status'='NOT_MARKED'
 returning *
 loop
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'RECORD_ABSENCE','attendance_records',a.id,null,to_jsonb(a));
 end loop;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'FINALIZE_SESSION_ATTENDANCE','sessions',target_session_id,before_session,
 (select to_jsonb(s) from public.sessions s where s.institute_id=target_institute_id and s.id=target_session_id)
 ||jsonb_build_object('finalization_id',f.id,'summary',app_private.finalization_result(f,'FINALIZED')->'summary'));
 return app_private.finalization_result(f,'FINALIZED');
end $$;
revoke all on function app_private.preview_session_finalization(uuid,uuid,uuid),app_private.finalize_session_attendance(uuid,uuid,uuid,text,boolean) from public,anon,authenticated;
grant execute on function app_private.preview_session_finalization(uuid,uuid,uuid),app_private.finalize_session_attendance(uuid,uuid,uuid,text,boolean) to authenticated;
create function public.preview_session_finalization(target_institute_id uuid,target_class_id uuid,target_session_id uuid)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.preview_session_finalization(target_institute_id,target_class_id,target_session_id)
$$;
create function public.finalize_session_attendance(target_institute_id uuid,target_class_id uuid,target_session_id uuid,confirmed_preview_token text,held_session_confirmed boolean)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.finalize_session_attendance(target_institute_id,target_class_id,target_session_id,confirmed_preview_token,held_session_confirmed)
$$;
revoke all on function public.preview_session_finalization(uuid,uuid,uuid),public.finalize_session_attendance(uuid,uuid,uuid,text,boolean) from public,anon,authenticated;
grant execute on function public.preview_session_finalization(uuid,uuid,uuid),public.finalize_session_attendance(uuid,uuid,uuid,text,boolean) to authenticated;

-- Frozen register uses only the materialized rows after real closure.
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

