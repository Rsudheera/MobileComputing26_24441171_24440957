-- PER-03.4 isolated rollback regression. Never run in hosted Supabase.
begin;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; ia uuid;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('TCF-'||gen_random_uuid(),'Synthetic Teacher Conflict','Synthetic','conflict@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,a,'OWNER_ADMIN','ACTIVE',now());
 perform set_config('tcf.ia',ia::text,true);
end $$;
set local role authenticated;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; sa uuid:='00000000-0000-0000-0000-000000000002';
 ia uuid:=current_setting('tcf.ia')::uuid;
 today date:=(now() at time zone 'Asia/Colombo')::date;
 d date:=today+7+((8-extract(isodow from today)::integer)%7);
 c1 uuid; c2 uuid; c3 uuid; c4 uuid; t1 uuid; t2 uuid; r1 uuid; r2 uuid;
 s1 uuid; s2 uuid; s3 uuid; s4 uuid; s5 uuid; result jsonb; p jsonb; detail_text text; n bigint;
begin
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',sa,'is_anonymous',false)::text,true);
 c1:=(public.class_operation(ia,'CREATE_CLASS','{"name":"Conflict class A","class_code":"TCF-A","subject":"Math"}')->>'id')::uuid;
 c2:=(public.class_operation(ia,'CREATE_CLASS','{"name":"Conflict class B","class_code":"TCF-B","subject":"Math"}')->>'id')::uuid;
 c3:=(public.class_operation(ia,'CREATE_CLASS','{"name":"Conflict class C","class_code":"TCF-C","subject":"Math"}')->>'id')::uuid;
 c4:=(public.class_operation(ia,'CREATE_CLASS','{"name":"Conflict class D","class_code":"TCF-D","subject":"Math"}')->>'id')::uuid;
 t1:=(public.teacher_operation(ia,'CREATE_TEACHER','{"teacher_code":"TCF-A","full_name":"Synthetic shared teacher"}')->>'id')::uuid;
 t2:=(public.teacher_operation(ia,'CREATE_TEACHER','{"teacher_code":"TCF-B","full_name":"Synthetic independent teacher"}')->>'id')::uuid;
 perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',jsonb_build_object('class_id',c1,'teacher_id',t1,'effective_from',today));
 perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',jsonb_build_object('class_id',c2,'teacher_id',t1,'effective_from',today));
 perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',jsonb_build_object('class_id',c3,'teacher_id',t2,'effective_from',today));
 p:=jsonb_build_object('class_id',c1,'weekday',1,'start_local_time','09:00','end_local_time','10:00','venue_name','TCF room A','effective_from',d);
 r1:=(public.class_operation(ia,'SET_SCHEDULE',p)->>'id')::uuid;
 begin
  perform public.class_operation(ia,'SET_SCHEDULE',p||jsonb_build_object('class_id',c2,'venue_name','TCF room B','start_local_time','09:30','end_local_time','10:30'));
  raise exception 'Teacher timetable overlap accepted';
 exception when exclusion_violation then
  get stacked diagnostics detail_text=pg_exception_detail;
  if detail_text is distinct from 'TEACHER_TIMETABLE_CONFLICT' then raise exception 'Unexpected timetable error %',detail_text; end if;
 end;
 r2:=(public.class_operation(ia,'SET_SCHEDULE',p||jsonb_build_object('class_id',c2,'venue_name','TCF room B','start_local_time','10:00','end_local_time','11:00'))->>'id')::uuid;
 perform public.class_operation(ia,'SET_SCHEDULE',p||jsonb_build_object('class_id',c3,'venue_name','TCF room C','start_local_time','09:30','end_local_time','10:30'));
 begin
  perform public.class_operation(ia,'SET_SCHEDULE',p||jsonb_build_object('class_id',c2,'venue_name','TCF room B','start_local_time','09:30','end_local_time','10:30','effective_from',d+7,'replace_rule_id',r2));
  raise exception 'Conflicting timetable replacement accepted';
 exception when exclusion_violation then
  get stacked diagnostics detail_text=pg_exception_detail;
  if detail_text is distinct from 'TEACHER_TIMETABLE_CONFLICT' then raise exception 'Unexpected replacement error %',detail_text; end if;
 end;
 if not exists(select 1 from public.class_schedule_rules where id=r2 and effective_to is null) then raise exception 'Failed replacement changed previous rule'; end if;
 begin
  perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',jsonb_build_object('class_id',c3,'teacher_id',t1,'effective_from',today));
  raise exception 'Conflicting assignment accepted';
 exception when exclusion_violation then
  get stacked diagnostics detail_text=pg_exception_detail;
  if detail_text is distinct from 'TEACHER_TIMETABLE_CONFLICT' then raise exception 'Unexpected assignment error %',detail_text; end if;
 end;
 -- Tuesday-Sunday common period includes no Monday occurrence.
 perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',jsonb_build_object('class_id',c3,'teacher_id',t1,'effective_from',d+1,'effective_to',d+6));
 -- A session on a day outside a weekly rule must be checked as a dated session.
 s3:=(public.class_operation(ia,'CREATE_SESSION',jsonb_build_object('class_id',c1,'starts_at',(d+1)::text||'T09:00:00+05:30','ends_at',(d+1)::text||'T10:00:00+05:30','venue_name','TCF room A'))->>'id')::uuid;
 s4:=(public.class_operation(ia,'CREATE_SESSION',jsonb_build_object('class_id',c4,'starts_at',(d+1)::text||'T09:30:00+05:30','ends_at',(d+1)::text||'T10:30:00+05:30','venue_name','TCF room D'))->>'id')::uuid;
 begin
  perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',jsonb_build_object('class_id',c4,'teacher_id',t1,'effective_from',today));
  raise exception 'Assignment to conflicting dated session accepted';
 exception when exclusion_violation then
  get stacked diagnostics detail_text=pg_exception_detail;
  if detail_text is distinct from 'TEACHER_SESSION_CONFLICT' then raise exception 'Unexpected dated assignment error %',detail_text; end if;
 end;
 -- The first Monday's class A has not been generated yet.
 begin
  perform public.class_operation(ia,'CREATE_SESSION',jsonb_build_object('class_id',c2,'starts_at',d::text||'T09:15:00+05:30','ends_at',d::text||'T09:45:00+05:30','venue_name','TCF room B'));
  raise exception 'Manual versus planned overlap accepted';
 exception when exclusion_violation then
  get stacked diagnostics detail_text=pg_exception_detail;
  if detail_text is distinct from 'TEACHER_CALENDAR_CONFLICT' then raise exception 'Unexpected mixed error %',detail_text; end if;
 end;
 result:=public.class_operation(ia,'GENERATE_SESSIONS',jsonb_build_object('class_id',c1,'from_date',d,'to_date',d+1));
 if result->>'created_count'<>'1' then raise exception 'Expected generated A'; end if;
 s1:=(result->'session_ids'->>0)::uuid;
 begin
  perform public.class_operation(ia,'CREATE_SESSION',jsonb_build_object('class_id',c2,'starts_at',d::text||'T09:15:00+05:30','ends_at',d::text||'T09:45:00+05:30','venue_name','TCF room B'));
  raise exception 'Manual versus dated overlap accepted';
 exception when exclusion_violation then
  get stacked diagnostics detail_text=pg_exception_detail;
  if detail_text is distinct from 'TEACHER_SESSION_CONFLICT' then raise exception 'Unexpected dated error %',detail_text; end if;
 end;
 result:=public.class_operation(ia,'GENERATE_SESSIONS',jsonb_build_object('class_id',c2,'from_date',d,'to_date',d+1));
 if result->>'created_count'<>'1' then raise exception 'Adjacent generation failed'; end if;
 s2:=(result->'session_ids'->>0)::uuid;
 perform public.class_operation(ia,'CANCEL_SESSION',jsonb_build_object('class_id',c1,'session_id',s1,'reason','Synthetic cancellation'));
 -- Cancelled exact occurrence releases its concrete slot; adjacent B session is safe.
 s5:=(public.class_operation(ia,'CREATE_SESSION',jsonb_build_object('class_id',c2,'starts_at',d::text||'T09:00:00+05:30','ends_at',d::text||'T10:00:00+05:30','venue_name','TCF room B'))->>'id')::uuid;
 select count(id) into n from public.audit_events where institute_id=ia;
 begin
  perform public.class_operation(ia,'RESCHEDULE_SESSION',jsonb_build_object('class_id',c1,'session_id',s3,'starts_at',d::text||'T09:15:00+05:30','ends_at',d::text||'T09:45:00+05:30','venue_name','TCF room A','reason','Synthetic rejected move'));
  raise exception 'Conflicting reschedule accepted';
 exception when exclusion_violation then
  get stacked diagnostics detail_text=pg_exception_detail;
  if detail_text is distinct from 'TEACHER_SESSION_CONFLICT' then raise exception 'Unexpected reschedule error %',detail_text; end if;
 end;
 if not exists(select 1 from public.sessions where id=s3 and status='SCHEDULED') or exists(select 1 from public.session_change_history where session_id=s3)
 or (select count(id) from public.audit_events where institute_id=ia)<>n then raise exception 'Failed reschedule was not atomic'; end if;
 perform public.class_operation(ia,'RESCHEDULE_SESSION',jsonb_build_object('class_id',c1,'session_id',s3,'starts_at',(d+1)::text||'T11:00:00+05:30','ends_at',(d+1)::text||'T12:00:00+05:30','venue_name','TCF room A','reason','Synthetic valid move'));
 -- Rescheduled original no longer blocks D's existing 09:30 session.
 perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',jsonb_build_object('class_id',c4,'teacher_id',t1,'effective_from',today));
 -- An existing dated session also blocks a newly introduced timetable.
 begin
  perform public.class_operation(ia,'SET_SCHEDULE',jsonb_build_object('class_id',c4,'weekday',2,'start_local_time','11:30','end_local_time','12:30','venue_name','TCF room D','effective_from',d+1));
  raise exception 'New rule over existing dated session accepted';
 exception when exclusion_violation then
  get stacked diagnostics detail_text=pg_exception_detail;
  if detail_text is distinct from 'TEACHER_CALENDAR_CONFLICT' then raise exception 'Unexpected rule versus session error %',detail_text; end if;
 end;
 perform set_config('tcf.c1',c1::text,true); perform set_config('tcf.c4',c4::text,true); perform set_config('tcf.day',d::text,true);
end $$;
reset role;
-- CI-only legacy simulation: data could predate the new guard. Insert one
-- synthetic future conflicting session with just this new trigger disabled,
-- inside this rollback-only test, then re-enable before the public RPC test.
alter table public.sessions disable trigger guard_teacher_calendar_session;
insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
values(current_setting('tcf.ia')::uuid,current_setting('tcf.c4')::uuid,current_setting('tcf.day')::date+14,
 ((current_setting('tcf.day')::date+14)::text||'T09:30:00+05:30')::timestamptz,
 ((current_setting('tcf.day')::date+14)::text||'T10:30:00+05:30')::timestamptz,'TCF legacy room D');
alter table public.sessions enable trigger guard_teacher_calendar_session;
set local role authenticated;
do $$
declare ia uuid:=current_setting('tcf.ia')::uuid; c1 uuid:=current_setting('tcf.c1')::uuid;
 d date:=current_setting('tcf.day')::date; detail_text text; n bigint;
begin
 select count(id) into n from public.audit_events where institute_id=ia;
 begin
  perform public.class_operation(ia,'GENERATE_SESSIONS',jsonb_build_object('class_id',c1,'from_date',d+7,'to_date',d+15));
  raise exception 'Conflicting generation accepted';
 exception when exclusion_violation then
  get stacked diagnostics detail_text=pg_exception_detail;
  if detail_text is distinct from 'TEACHER_SESSION_CONFLICT' then raise exception 'Unexpected generation error %',detail_text; end if;
 end;
 if exists(select 1 from public.sessions where class_id=c1 and session_date in (d+7,d+14))
 or (select count(id) from public.audit_events where institute_id=ia)<>n then raise exception 'Generation partial writes persisted'; end if;
end $$;
reset role;
do $$ begin
 if has_function_privilege('anon','app_private.assert_teacher_time_conflicts(uuid,uuid,uuid,uuid)','EXECUTE')
 or has_function_privilege('authenticated','app_private.assert_teacher_time_conflicts(uuid,uuid,uuid,uuid)','EXECUTE')
 or has_function_privilege('authenticated','app_private.guard_teacher_calendar_insert()','EXECUTE')
 or (select prosecdef from pg_proc where oid='app_private.assert_teacher_time_conflicts(uuid,uuid,uuid,uuid)'::regprocedure)
 or (select count(*) from pg_trigger where tgname in ('guard_teacher_calendar_assignment','guard_teacher_calendar_rule','guard_teacher_calendar_session') and tgenabled='O')<>3
 then raise exception 'Unexpected teacher conflict privileges/triggers'; end if;
end $$;
select 'PER-03.4 teacher calendar conflict assertions completed' as test_result;
rollback;
do $$ begin if exists(select 1 from public.class_teacher_assignments) or exists(select 1 from public.teachers) then raise exception 'Teacher conflict fixtures persisted'; end if; end $$;
select 'PER-03.4 teacher conflict rollback verified' as test_result;
