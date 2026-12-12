-- ENR-02.1 disposable rollback-only SQL regression.
begin;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; b uuid:=gen_random_uuid(); s uuid:=gen_random_uuid(); sb uuid:=gen_random_uuid(); ss uuid:=gen_random_uuid(); ia uuid; ib uuid; ma uuid; ms uuid; cs uuid; st uuid; hist uuid; d date;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 insert into auth.users(id,email,email_confirmed_at) values(b,'enr-b@example.invalid',now()),(s,'enr-staff@example.invalid',now());
 insert into auth.sessions(id,user_id) values(sb,b),(ss,s);
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('ENR-'||gen_random_uuid(),'Synthetic enrolment A','Synthetic','a@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('ENR-'||gen_random_uuid(),'Synthetic enrolment B','Synthetic','b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,a,'OWNER_ADMIN','ACTIVE',now()) returning id into ma;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ib,b,'OWNER_ADMIN','ACTIVE',now());
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,s,'ADMIN_STAFF','ACTIVE',now()) returning id into ms;
 insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,ms,'ENROLMENT_MANAGE',ma);
 select (now() at time zone timezone)::date into d from public.institutes where id=ia;
 -- Seed an elapsed planned enrolment only in this rollback transaction, to test completion.
 insert into public.classes(institute_id,class_code,name,subject) values(ia,'ENR-HIST','Synthetic historical class','Math') returning id into cs;
 insert into public.students(institute_id,student_code,full_name) values(ia,'ENR-HIST','Synthetic historical learner') returning id into st;
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id) values(ia,st,cs,d-10,d-1,ma) returning id into hist;
 perform set_config('enr.ia',ia::text,true); perform set_config('enr.ib',ib::text,true);
 perform set_config('enr.b',b::text,true); perform set_config('enr.sb',sb::text,true);
 perform set_config('enr.s',s::text,true); perform set_config('enr.ss',ss::text,true); perform set_config('enr.ms',ms::text,true);
 perform set_config('enr.hist',hist::text,true); perform set_config('enr.histclass',cs::text,true); perform set_config('enr.histstudent',st::text,true);
end $$;
set local role authenticated;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; sa uuid:='00000000-0000-0000-0000-000000000002'; b uuid:=current_setting('enr.b')::uuid; s uuid:=current_setting('enr.s')::uuid; ia uuid:=current_setting('enr.ia')::uuid; ib uuid:=current_setting('enr.ib')::uuid;
 d date; c1 uuid; c2 uuid; cb uuid; s1 uuid; s2 uuid; foreign_student uuid; eb uuid; e1 uuid; e2 uuid; e3 uuid; e4 uuid; e5 uuid; t uuid; ta1 uuid; ta2 uuid;
 hist uuid:=current_setting('enr.hist')::uuid; p jsonb; res jsonb; n bigint;
begin
 perform set_config('request.jwt.claim.sub',b::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','session_id',current_setting('enr.sb'),'is_anonymous',false)::text,true);
 d:=(now() at time zone 'Asia/Colombo')::date;
 cb:=(public.class_operation(ib,'CREATE_CLASS','{"name":"Synthetic B class","class_code":"ENR-B","subject":"Math"}')->>'id')::uuid;
 foreign_student:=(public.student_operation(ib,'CREATE_STUDENT','{"student_code":"ENR-B","full_name":"Synthetic B learner"}')->>'id')::uuid;
 eb:=(public.enrolment_operation(ib,'CREATE_ENROLMENT',jsonb_build_object('student_id',foreign_student,'class_id',cb,'start_date',d+10))->>'id')::uuid;
 perform set_config('request.jwt.claim.sub',a::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',sa,'is_anonymous',false)::text,true);
 c1:=(public.class_operation(ia,'CREATE_CLASS','{"name":"Synthetic class one","class_code":"ENR-1","subject":"Math"}')->>'id')::uuid;
 c2:=(public.class_operation(ia,'CREATE_CLASS','{"name":"Synthetic class two","class_code":"ENR-2","subject":"Science"}')->>'id')::uuid;
 s1:=(public.student_operation(ia,'CREATE_STUDENT','{"student_code":"ENR-1","full_name":"Synthetic learner one"}')->>'id')::uuid;
 s2:=(public.student_operation(ia,'CREATE_STUDENT','{"student_code":"ENR-2","full_name":"Synthetic learner two"}')->>'id')::uuid;
 t:=(public.teacher_operation(ia,'CREATE_TEACHER','{"teacher_code":"ENR-1","full_name":"Synthetic teacher"}')->>'id')::uuid;
 ta1:=(public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',jsonb_build_object('class_id',c1,'teacher_id',t,'effective_from',d))->>'id')::uuid;
 ta2:=(public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',jsonb_build_object('class_id',c2,'teacher_id',t,'effective_from',d))->>'id')::uuid;
 p:=jsonb_build_object('student_id',s1,'class_id',c1,'start_date',d,'end_date',d+10);
 e1:=(public.enrolment_operation(ia,'CREATE_ENROLMENT',p)->>'id')::uuid;
 e2:=(public.enrolment_operation(ia,'CREATE_ENROLMENT',p||jsonb_build_object('class_id',c2))->>'id')::uuid;
 e3:=(public.enrolment_operation(ia,'CREATE_ENROLMENT',p||jsonb_build_object('student_id',s2))->>'id')::uuid;
 e4:=(public.enrolment_operation(ia,'CREATE_ENROLMENT',p||jsonb_build_object('start_date',d+10,'end_date',null))->>'id')::uuid;
 if (select count(*) from public.enrolments where class_id=c1 and start_date<=d and (end_date is null or end_date>d))<>2
 or (select count(*) from public.enrolments where class_id=c2 and start_date<=d and (end_date is null or end_date>d))<>1
 or exists(select 1 from public.enrolments where id=eb) then raise exception 'Distinct roster or tenant isolation failed'; end if;
 begin perform public.enrolment_operation(ia,'CREATE_ENROLMENT',p); raise exception 'Duplicate accepted'; exception when exclusion_violation then null; end;
 begin perform public.enrolment_operation(ia,'CREATE_ENROLMENT',p||jsonb_build_object('start_date',d+5,'end_date',d+11)); raise exception 'Overlap accepted'; exception when exclusion_violation then null; end;
 begin perform public.enrolment_operation(ia,'CREATE_ENROLMENT',p||jsonb_build_object('start_date',d-1)); raise exception 'Backdated start accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.enrolment_operation(ia,'CREATE_ENROLMENT',p||jsonb_build_object('end_date',d)); raise exception 'Empty period accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.enrolment_operation(ia,'CREATE_ENROLMENT',p||'{"start_date":"2027-02-30"}'); raise exception 'Invalid date accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.enrolment_operation(ia,'CREATE_ENROLMENT',p||jsonb_build_object('class_id',cb)); raise exception 'Foreign class accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.enrolment_operation(ia,'CREATE_ENROLMENT',p||jsonb_build_object('student_id',foreign_student)); raise exception 'Foreign student accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.enrolment_operation(ib,'CREATE_ENROLMENT',p); raise exception 'Foreign tenant write'; exception when insufficient_privilege then null; end;
 begin perform public.enrolment_operation(ia,'WITHDRAW_ENROLMENT',jsonb_build_object('enrolment_id',eb,'end_date',d)); raise exception 'Foreign withdrawal'; exception when invalid_parameter_value then null; end;
 begin update public.enrolments set status='WITHDRAWN' where id=e1; raise exception 'Direct write'; exception when insufficient_privilege then null; end;
 begin perform public.student_operation(ia,'ARCHIVE_STUDENT',jsonb_build_object('student_id',s1)); raise exception 'Enrolled student archived'; exception when invalid_parameter_value then null; end;
 -- Remove assignment guard so the enrolment guard alone is tested.
 perform public.teacher_assignment_operation(ia,'REMOVE_TEACHER_ASSIGNMENT',jsonb_build_object('assignment_id',ta1,'effective_to',d));
 begin perform public.class_operation(ia,'ARCHIVE_CLASS',jsonb_build_object('class_id',c1)); raise exception 'Enrolled class archived'; exception when invalid_parameter_value then null; end;
 begin perform public.enrolment_operation(ia,'WITHDRAW_ENROLMENT',jsonb_build_object('enrolment_id',e1,'end_date',d+11)); raise exception 'Extended period accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.enrolment_operation(ia,'COMPLETE_ENROLMENT',jsonb_build_object('enrolment_id',e1,'end_date',d+1)); raise exception 'Future completion accepted'; exception when invalid_parameter_value then null; end;
 res:=public.enrolment_operation(ia,'WITHDRAW_ENROLMENT',jsonb_build_object('enrolment_id',e1,'end_date',d+5));
 if res->>'status'<>'WITHDRAWN' or not exists(select 1 from public.enrolments where id=e1 and start_date<=d+4 and end_date>d+4) then raise exception 'Withdrawal history/coverage failed'; end if;
 begin perform public.enrolment_operation(ia,'CREATE_ENROLMENT',p||jsonb_build_object('start_date',d+4,'end_date',d+5)); raise exception 'Closed period overlap accepted'; exception when exclusion_violation then null; end;
 e5:=(public.enrolment_operation(ia,'CREATE_ENROLMENT',p||jsonb_build_object('start_date',d+5,'end_date',d+10))->>'id')::uuid;
 select count(id) into n from public.audit_events where entity_id=e1 and entity_type='enrolments';
 perform public.enrolment_operation(ia,'WITHDRAW_ENROLMENT',jsonb_build_object('enrolment_id',e1,'end_date',d+5));
 if n<>2 or (select count(id) from public.audit_events where entity_id=e1 and entity_type='enrolments')<>n then raise exception 'Withdrawal replay audit'; end if;
 begin perform public.enrolment_operation(ia,'WITHDRAW_ENROLMENT',jsonb_build_object('enrolment_id',e1,'end_date',d+4)); raise exception 'Closed row changed'; exception when invalid_parameter_value then null; end;
 perform public.enrolment_operation(ia,'WITHDRAW_ENROLMENT',jsonb_build_object('enrolment_id',e4,'end_date',d+10));
 if not exists(select 1 from public.enrolments where id=e4 and status='WITHDRAWN' and start_date=end_date) then raise exception 'Future cancellation history missing'; end if;
 res:=public.enrolment_operation(ia,'COMPLETE_ENROLMENT',jsonb_build_object('enrolment_id',hist,'end_date',d-1));
 if res->>'status'<>'COMPLETED' then raise exception 'Completion failed'; end if;
 perform public.student_operation(ia,'ARCHIVE_STUDENT',jsonb_build_object('student_id',current_setting('enr.histstudent')));
 perform public.class_operation(ia,'ARCHIVE_CLASS',jsonb_build_object('class_id',current_setting('enr.histclass')));
 if not exists(select 1 from public.enrolments where id=hist and status='COMPLETED') then raise exception 'History lost'; end if;
 perform set_config('request.jwt.claim.sub',s::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',s,'role','authenticated','session_id',current_setting('enr.ss'),'is_anonymous',false)::text,true);
 if not exists(select 1 from public.enrolments where id=e3) then raise exception 'Authorized staff cannot read'; end if;
 perform public.enrolment_operation(ia,'WITHDRAW_ENROLMENT',jsonb_build_object('enrolment_id',e3,'end_date',d));
 perform public.enrolment_operation(ia,'CREATE_ENROLMENT',p||jsonb_build_object('student_id',s2,'start_date',d+10,'end_date',d+20));
 perform set_config('request.jwt.claim.sub',a::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.enrolment_operation(ia,'WITHDRAW_ENROLMENT',jsonb_build_object('enrolment_id',e2,'end_date',d)); raise exception 'Invalid session allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
delete from public.membership_permissions where membership_id=current_setting('enr.ms')::uuid and permission_code='ENROLMENT_MANAGE';
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub',current_setting('enr.s'),true); perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('enr.s'),'role','authenticated','session_id',current_setting('enr.ss'),'is_anonymous',false)::text,true);
 if exists(select 1 from public.enrolments) then raise exception 'Revoked staff can read'; end if;
 begin perform public.enrolment_operation(current_setting('enr.ia')::uuid,'CREATE_ENROLMENT','{}'); raise exception 'Revoked staff can write'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if not (select relrowsecurity from pg_class where oid='public.enrolments'::regclass)
 or has_table_privilege('authenticated','public.enrolments','INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
 or has_table_privilege('anon','public.enrolments','SELECT')
 or has_function_privilege('anon','public.enrolment_operation(uuid,text,jsonb)','EXECUTE')
 or has_function_privilege('anon','app_private.enrolment_operation(uuid,text,jsonb)','EXECUTE')
 or has_function_privilege('authenticated','app_private.guard_enrolment_period()','EXECUTE') then raise exception 'Unexpected grants'; end if;
end $$;
select 'ENR-02.1 enrolment assertions completed' as test_result;
rollback;
do $$ begin if exists(select 1 from public.enrolments) then raise exception 'Enrolment fixtures persisted'; end if; end $$;
