-- CLS-02.8 rollback regression. CI synthetic auth bootstrap supplies the user.
-- Never run in production. No persistent application fixtures.
begin;
do $$
declare u uuid:='00000000-0000-0000-0000-000000000001'; sid uuid; ia uuid; ib uuid; foreign_class uuid;
begin
 select s.id into sid from auth.sessions s join auth.users a on a.id=s.user_id
 where a.id=u and a.email_confirmed_at is not null and (s.not_after is null or s.not_after>now())
 order by s.created_at desc limit 1;
 if sid is null then raise exception 'Confirmed disposable test identity required'; end if;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('GEN-'||gen_random_uuid(),'Synthetic recurrence A','Synthetic','a@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('GEN-'||gen_random_uuid(),'Synthetic recurrence B','Synthetic','b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at)
 values(ia,u,'OWNER_ADMIN','ACTIVE',now()),(ib,u,'ADMIN_STAFF','ACTIVE',now());
 insert into public.classes(institute_id,class_code,name,subject)
 values(ib,'FOREIGN-GEN','Synthetic foreign','Math') returning id into foreign_class;
 perform set_config('gen.user',u::text,true);
 perform set_config('gen.session',sid::text,true);
 perform set_config('gen.ia',ia::text,true);
 perform set_config('gen.ib',ib::text,true);
 perform set_config('gen.foreign_class',foreign_class::text,true);
end $$;
set local role authenticated;
do $$
declare u uuid:=current_setting('gen.user')::uuid; sid uuid:=current_setting('gen.session')::uuid;
 ia uuid:=current_setting('gen.ia')::uuid; ib uuid:=current_setting('gen.ib')::uuid;
 cid uuid; other_class uuid; empty_class uuid; rule1 uuid; rule2 uuid; first_id uuid; second_id uuid; replacement_id uuid;
 today date:=(now() at time zone 'Asia/Colombo')::date;
 d date:=date_trunc('week',now() at time zone 'Asia/Colombo')::date+14;
 payload jsonb; rule jsonb; result jsonb; saved_audit_count bigint; saved_session_count bigint;
begin
 perform set_config('request.jwt.claim.sub',u::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','session_id',sid,'is_anonymous',false)::text,true);
 cid:=(public.class_operation(ia,'CREATE_CLASS','{"name":"Synthetic recurrence","class_code":"GEN-01","subject":"Math"}')->>'id')::uuid;
 other_class:=(public.class_operation(ia,'CREATE_CLASS','{"name":"Synthetic conflict","class_code":"GEN-02","subject":"Science"}')->>'id')::uuid;
 empty_class:=(public.class_operation(ia,'CREATE_CLASS','{"name":"Synthetic empty","class_code":"GEN-03","subject":"Math"}')->>'id')::uuid;
 payload:=jsonb_build_object('class_id',cid,'from_date',d,'to_date',d+21);
 result:=public.class_operation(ia,'GENERATE_SESSIONS',payload);
 if result->>'operation'<>'GENERATE_SESSIONS' or result->>'id'<>cid::text or (result->>'created_count')::int<>0 or result->'session_ids'<>'[]'::jsonb then raise exception 'Empty timetable response failed'; end if;
 begin perform public.class_operation(ib,'GENERATE_SESSIONS',payload); raise exception 'Staff generation allowed'; exception when insufficient_privilege then null; end;
 begin perform public.class_operation(gen_random_uuid(),'GENERATE_SESSIONS',payload); raise exception 'Nonmember generation allowed'; exception when insufficient_privilege then null; end;
 begin perform public.class_operation(ia,'GENERATE_SESSIONS',payload||jsonb_build_object('class_id',current_setting('gen.foreign_class')::uuid)); raise exception 'Foreign class generation allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.class_operation(ia,'GENERATE_SESSIONS',payload||jsonb_build_object('from_date','tomorrow')); raise exception 'Relative date accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.class_operation(ia,'GENERATE_SESSIONS',payload||jsonb_build_object('to_date',d)); raise exception 'Empty date range accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.class_operation(ia,'GENERATE_SESSIONS',payload||jsonb_build_object('to_date',d+91)); raise exception 'Oversized range accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.class_operation(ia,'GENERATE_SESSIONS',payload||jsonb_build_object('from_date',today-1)); raise exception 'Past range accepted'; exception when invalid_parameter_value then null; end;
 rule:=jsonb_build_object('class_id',cid,'weekday',1,'start_local_time','16:00','end_local_time','18:00','venue_name','Synthetic recurrence hall','effective_from',d);
 rule1:=(public.class_operation(ia,'SET_SCHEDULE',rule)->>'id')::uuid;
 rule2:=(public.class_operation(ia,'SET_SCHEDULE',rule||jsonb_build_object('replace_rule_id',rule1,'effective_from',d+14,'start_local_time','15:00'))->>'id')::uuid;
 result:=public.class_operation(ia,'GENERATE_SESSIONS',payload);
 if (result->>'created_count')::int<>3 or (result->>'skipped_existing_count')::int<>0 or jsonb_array_length(result->'session_ids')<>3 then raise exception 'Three occurrences expected'; end if;
 if (select count(*) from public.sessions where class_id=cid and status='SCHEDULED' and
 ((session_date in(d,d+7) and starts_at=(session_date+time '16:00') at time zone 'Asia/Colombo') or
 (session_date=d+14 and starts_at=(session_date+time '15:00') at time zone 'Asia/Colombo')) and
 ends_at=(session_date+time '18:00') at time zone 'Asia/Colombo')<>3
 then raise exception 'Effective version, weekday, local time or UTC conversion failed'; end if;
 if exists(select 1 from public.sessions where class_id=cid and session_date>=d+21) then raise exception 'Exclusive end violated'; end if;
 select id into first_id from public.sessions where class_id=cid and session_date=d;
 select id into second_id from public.sessions where class_id=cid and session_date=d+7;
 if (select count(id) from public.audit_events where institute_id=ia and action='GENERATE_SESSIONS')<>3 then raise exception 'Per-session audit missing'; end if;
 select count(id) into saved_audit_count from public.audit_events where institute_id=ia;
 result:=public.class_operation(ia,'GENERATE_SESSIONS',payload);
 if (result->>'created_count')::int<>0 or (result->>'skipped_existing_count')::int<>3 or (select count(id) from public.audit_events where institute_id=ia)<>saved_audit_count then raise exception 'Repeated generation not idempotent'; end if;
 perform public.class_operation(ia,'CANCEL_SESSION',jsonb_build_object('class_id',cid,'session_id',first_id,'reason','Synthetic cancellation'));
 replacement_id:=(public.class_operation(ia,'RESCHEDULE_SESSION',jsonb_build_object('class_id',cid,'session_id',second_id,'reason','Synthetic reschedule','starts_at',(d+8)::text||'T16:00:00+05:30','ends_at',(d+8)::text||'T18:00:00+05:30','venue_name','Synthetic recurrence hall'))->>'id')::uuid;
 result:=public.class_operation(ia,'GENERATE_SESSIONS',payload);
 if (result->>'created_count')::int<>0 or (result->>'skipped_existing_count')::int<>3 or
 not exists(select 1 from public.sessions where id=first_id and status='CANCELLED') or
 not exists(select 1 from public.sessions where id=second_id and status='RESCHEDULED') or
 not exists(select 1 from public.sessions where id=replacement_id and rescheduled_from_session_id=second_id and status='SCHEDULED')
 then raise exception 'Cancelled or rescheduled occurrence recreated'; end if;
 perform public.class_operation(ia,'SET_SCHEDULE',rule||jsonb_build_object('replace_rule_id',rule2,'effective_from',d+21,'start_local_time','14:00','end_local_time','16:00'));
 result:=public.class_operation(ia,'GENERATE_SESSIONS',payload||jsonb_build_object('to_date',d+28));
 if (result->>'created_count')::int<>1 or (result->>'skipped_existing_count')::int<>3 or
 not exists(select 1 from public.sessions where class_id=cid and session_date=d+21 and starts_at=(d+21+time '14:00') at time zone 'Asia/Colombo')
 then raise exception 'Timetable edit did not preserve original occurrences'; end if;
 -- Second occurrence conflicts with another class in the same normalized venue.
 perform public.class_operation(ia,'CREATE_SESSION',jsonb_build_object('class_id',other_class,'starts_at',(d+35)::text||'T14:30:00+05:30','ends_at',(d+35)::text||'T15:30:00+05:30','venue_name','synthetic RECURRENCE hall'));
 select count(*) into saved_session_count from public.sessions where class_id=cid;
 select count(id) into saved_audit_count from public.audit_events where institute_id=ia;
 begin
 perform public.class_operation(ia,'GENERATE_SESSIONS',jsonb_build_object('class_id',cid,'from_date',d+28,'to_date',d+42));
 raise exception 'Venue conflict accepted';
 exception when exclusion_violation then null; end;
 if (select count(*) from public.sessions where class_id=cid)<>saved_session_count or
 (select count(id) from public.audit_events where institute_id=ia)<>saved_audit_count then raise exception 'Conflict left partial batch or audit'; end if;
 -- Same class overlap is rejected even if its venue differs.
 perform public.class_operation(ia,'CREATE_SESSION',jsonb_build_object('class_id',cid,'starts_at',(d+42)::text||'T15:00:00+05:30','ends_at',(d+42)::text||'T17:00:00+05:30','venue_name','Different synthetic venue'));
 begin perform public.class_operation(ia,'GENERATE_SESSIONS',jsonb_build_object('class_id',cid,'from_date',d+42,'to_date',d+43)); raise exception 'Same-class conflict accepted'; exception when exclusion_violation then null; end;
 -- Manual session at identical start is preserved rather than duplicated.
 perform public.class_operation(ia,'CREATE_SESSION',jsonb_build_object('class_id',cid,'starts_at',(d+49)::text||'T14:00:00+05:30','ends_at',(d+49)::text||'T15:00:00+05:30','venue_name','Manual venue'));
 result:=public.class_operation(ia,'GENERATE_SESSIONS',jsonb_build_object('class_id',cid,'from_date',d+49,'to_date',d+50));
 if (result->>'created_count')::int<>0 or (result->>'skipped_existing_count')::int<>1 or
 not exists(select 1 from public.sessions where class_id=cid and session_date=d+49 and venue_name='Manual venue' and ends_at=(d+49+time '15:00') at time zone 'Asia/Colombo')
 then raise exception 'Manual occurrence rewritten'; end if;
 -- Same-day elapsed occurrence is skipped; archived classes cannot generate.
 perform public.class_operation(ia,'SET_SCHEDULE',jsonb_build_object('class_id',empty_class,'weekday',extract(isodow from today)::int,'start_local_time','00:00','end_local_time','00:01','venue_name','Synthetic early venue','effective_from',today));
 result:=public.class_operation(ia,'GENERATE_SESSIONS',jsonb_build_object('class_id',empty_class,'from_date',today,'to_date',today+1));
 if (result->>'created_count')::int<>0 or (result->>'skipped_past_count')::int<>1 then raise exception 'Elapsed occurrence not skipped'; end if;
 perform public.class_operation(ia,'ARCHIVE_CLASS',jsonb_build_object('class_id',empty_class));
 begin perform public.class_operation(ia,'GENERATE_SESSIONS',payload||jsonb_build_object('class_id',empty_class)); raise exception 'Archived class generation allowed'; exception when invalid_parameter_value then null; end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.class_operation(ia,'GENERATE_SESSIONS',payload); raise exception 'Missing live session accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
set local role anon;
do $$ begin
 begin perform public.class_operation(gen_random_uuid(),'GENERATE_SESSIONS','{}'); raise exception 'Anonymous execute allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
select 'CLS-02 recurring generation assertions completed' as test_result;
rollback;
