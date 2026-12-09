-- Development only. Substitute confirmed disposable user with live session privately.
begin;
do $$
declare u uuid:='00000000-0000-0000-0000-000000000001'; sid uuid; ia uuid; ib uuid; foreign_class uuid;
begin
 select s.id into sid from auth.sessions s join auth.users a on a.id=s.user_id where a.id=u and a.email_confirmed_at is not null and (s.not_after is null or s.not_after>now()) order by s.created_at desc limit 1;
 if sid is null then raise exception 'Confirmed test identity with live session required'; end if;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at) values('CLSOP-'||gen_random_uuid(),'Synthetic A','Synthetic','a@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at) values('CLSOP-'||gen_random_uuid(),'Synthetic B','Synthetic','b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,u,'OWNER_ADMIN','ACTIVE',now());
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ib,u,'ADMIN_STAFF','ACTIVE',now());
 insert into public.classes(institute_id,class_code,name,subject) values(ib,'FOREIGN-01','Synthetic foreign class','Math') returning id into foreign_class;
 perform set_config('clsop.foreign_class',foreign_class::text,true);
 perform set_config('clsop.user',u::text,true); perform set_config('clsop.session',sid::text,true); perform set_config('clsop.ia',ia::text,true); perform set_config('clsop.ib',ib::text,true);
end $$;
set local role authenticated;
do $$
declare u uuid:=current_setting('clsop.user')::uuid; sid uuid:=current_setting('clsop.session')::uuid; ia uuid:=current_setting('clsop.ia')::uuid; ib uuid:=current_setting('clsop.ib')::uuid;
 cid uuid; sid1 uuid; sid2 uuid; rule1 uuid; day1 date:=(now() at time zone 'Asia/Colombo')::date+7; p jsonb; start1 text; end1 text; start2 text; end2 text;
begin
 perform set_config('request.jwt.claim.sub',u::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','session_id',sid,'is_anonymous',false)::text,true);
 p:=jsonb_build_object('name','Synthetic Math','subject','Mathematics','class_code','MATH-01','capacity',30);
 cid:=(public.class_operation(ia,'CREATE_CLASS',p)->>'id')::uuid;
 begin perform public.class_operation(ib,'CREATE_CLASS',p); raise exception 'Foreign institute write allowed'; exception when insufficient_privilege then null; end;
 begin perform public.class_operation(ia,'ARCHIVE_CLASS',jsonb_build_object('class_id',current_setting('clsop.foreign_class')::uuid)); raise exception 'Foreign class ID accepted'; exception when invalid_parameter_value then null; end;
 begin insert into public.classes(institute_id,class_code,name,subject) values(ia,'DIRECT-DENIED','Direct denied','Math'); raise exception 'Direct class insert allowed'; exception when insufficient_privilege then null; end;
 begin perform public.class_operation(ia,'CREATE_CLASS',p); raise exception 'Duplicate code accepted'; exception when unique_violation then null; end;
 perform public.class_operation(ia,'UPDATE_CLASS',p||jsonb_build_object('class_id',cid,'name','Synthetic Math Updated'));
 if not exists(select 1 from public.classes where id=cid and name='Synthetic Math Updated') then raise exception 'Class update failed'; end if;
 perform public.class_operation(ia,'SET_MONTHLY_FEE',jsonb_build_object('class_id',cid,'amount',2000,'due_day',10,'effective_from',day1));
 perform public.class_operation(ia,'SET_MONTHLY_FEE',jsonb_build_object('class_id',cid,'amount',2500,'due_day',10,'effective_from',day1+30));
 if (select count(*) from public.class_fee_settings where class_id=cid)<>2 or not exists(select 1 from public.class_fee_settings where class_id=cid and amount=2000 and effective_to=day1+30) then raise exception 'Fee history failed'; end if;
 begin perform public.class_operation(ia,'SET_MONTHLY_FEE',jsonb_build_object('class_id',cid,'amount',0,'due_day',10,'effective_from',day1+60)); raise exception 'Invalid fee accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.class_operation(ia,'SET_MONTHLY_FEE',jsonb_build_object('class_id',cid,'amount',2500,'due_day',10,'effective_from','infinity')); raise exception 'Infinite fee date accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.class_operation(ia,'SET_MONTHLY_FEE',jsonb_build_object('class_id',cid,'amount',2500,'due_day',10,'effective_from','tomorrow')); raise exception 'Relative fee date accepted'; exception when invalid_parameter_value then null; end;
 p:=jsonb_build_object('class_id',cid,'weekday',1,'start_local_time','16:00','end_local_time','18:00','venue_name','Synthetic Hall','effective_from',day1);
 rule1:=(public.class_operation(ia,'SET_SCHEDULE',p)->>'id')::uuid;
 begin perform public.class_operation(ia,'SET_SCHEDULE',p||jsonb_build_object('start_local_time','17:00')); raise exception 'Timetable overlap accepted'; exception when exclusion_violation then null; end;
 begin perform public.class_operation(ia,'SET_SCHEDULE',p||jsonb_build_object('effective_from','infinity')); raise exception 'Infinite timetable date accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.class_operation(ia,'SET_SCHEDULE',p||jsonb_build_object('end_local_time','24:00')); raise exception 'Midnight rollover accepted'; exception when invalid_parameter_value then null; end;
 perform public.class_operation(ia,'SET_SCHEDULE',p||jsonb_build_object('replace_rule_id',rule1,'effective_from',day1+7,'start_local_time','15:00'));
 if not exists(select 1 from public.class_schedule_rules where id=rule1 and effective_to=day1+7) then raise exception 'Schedule history failed'; end if;
 start1:=day1::text||'T16:00:00+05:30'; end1:=day1::text||'T18:00:00+05:30';
 start2:=(day1+1)::text||'T16:00:00+05:30'; end2:=(day1+1)::text||'T18:00:00+05:30';
 p:=jsonb_build_object('class_id',cid,'starts_at',start1,'ends_at',end1,'venue_name','Synthetic Hall');
 sid1:=(public.class_operation(ia,'CREATE_SESSION',p)->>'id')::uuid;
 begin perform public.class_operation(ia,'CREATE_SESSION',p); raise exception 'Session conflict accepted'; exception when exclusion_violation then null; end;
 begin perform public.class_operation(ia,'CREATE_SESSION',p||jsonb_build_object('starts_at',day1::text||' 19:00:00+05:30','ends_at',day1::text||' 20:00:00+05:30')); raise exception 'Noncanonical timestamp accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.class_operation(ia,'ARCHIVE_CLASS',jsonb_build_object('class_id',cid)); raise exception 'Archive with scheduled sessions allowed'; exception when invalid_parameter_value then null; end;
 sid2:=(public.class_operation(ia,'RESCHEDULE_SESSION',p||jsonb_build_object('session_id',sid1,'starts_at',start2,'ends_at',end2,'reason','Synthetic change'))->>'id')::uuid;
 if not exists(select 1 from public.sessions where id=sid1 and status='RESCHEDULED') or not exists(select 1 from public.sessions where id=sid2 and rescheduled_from_session_id=sid1 and session_date=day1+1) then raise exception 'Reschedule history failed'; end if;
 perform public.class_operation(ia,'CANCEL_SESSION',jsonb_build_object('class_id',cid,'session_id',sid2,'reason','Synthetic cancellation'));
 if not exists(select 1 from public.sessions where id=sid2 and status='CANCELLED') or (select count(*) from public.session_change_history where session_id in(sid1,sid2))<>2 then raise exception 'Cancellation/history failed'; end if;
 perform public.class_operation(ia,'ARCHIVE_CLASS',jsonb_build_object('class_id',cid));
 if not exists(select 1 from public.classes where id=cid and archived_at is not null) then raise exception 'Archive failed'; end if;
 if (select count(id) from public.audit_events where institute_id=ia)<>10 then raise exception 'Audit count mismatch'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.class_operation(ia,'CREATE_CLASS',jsonb_build_object('name','Denied','subject','Math','class_code','DENIED')); raise exception 'Missing session accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
set local role anon;
do $$ begin
 begin perform public.class_operation(gen_random_uuid(),'CREATE_CLASS','{}'); raise exception 'Anon execute allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
select 'CLS-02 core operation assertions completed' as test_result;
rollback;
