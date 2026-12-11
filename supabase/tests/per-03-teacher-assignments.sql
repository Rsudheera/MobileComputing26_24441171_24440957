-- PER-03.3 isolated rollback regression.
begin;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; b uuid:=gen_random_uuid(); sb uuid:=gen_random_uuid(); ia uuid; ib uuid;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 insert into auth.users(id,email,email_confirmed_at) values(b,'assignment-b@example.invalid',now());
 insert into auth.sessions(id,user_id) values(sb,b);
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('ASG-'||gen_random_uuid(),'Synthetic Assignment A','Synthetic','a@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('ASG-'||gen_random_uuid(),'Synthetic Assignment B','Synthetic','b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values
 (ia,a,'OWNER_ADMIN','ACTIVE',now()),(ib,b,'OWNER_ADMIN','ACTIVE',now()),(ib,a,'ADMIN_STAFF','ACTIVE',now());
 perform set_config('asg.a',a::text,true); perform set_config('asg.b',b::text,true); perform set_config('asg.sb',sb::text,true);
 perform set_config('asg.ia',ia::text,true); perform set_config('asg.ib',ib::text,true);
end $$;
set local role authenticated;
do $$
declare a uuid:=current_setting('asg.a')::uuid; b uuid:=current_setting('asg.b')::uuid;
 sa uuid:='00000000-0000-0000-0000-000000000002'; sb uuid:=current_setting('asg.sb')::uuid;
 ia uuid:=current_setting('asg.ia')::uuid; ib uuid:=current_setting('asg.ib')::uuid;
 d date:=(now() at time zone 'Asia/Colombo')::date; c1 uuid; c2 uuid; t1 uuid; t2 uuid; cb uuid; tb uuid; ab uuid; a1 uuid; a2 uuid; a3 uuid; a4 uuid;
 p jsonb; n bigint;
begin
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','session_id',sb,'is_anonymous',false)::text,true);
 cb:=(public.class_operation(ib,'CREATE_CLASS','{"name":"Foreign class","class_code":"ASG-B","subject":"Math"}')->>'id')::uuid;
 tb:=(public.teacher_operation(ib,'CREATE_TEACHER','{"teacher_code":"ASG-B","full_name":"Synthetic B"}')->>'id')::uuid;
 ab:=(public.teacher_assignment_operation(ib,'ASSIGN_TEACHER',jsonb_build_object('class_id',cb,'teacher_id',tb,'effective_from',d))->>'id')::uuid;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',sa,'is_anonymous',false)::text,true);
 c1:=(public.class_operation(ia,'CREATE_CLASS','{"name":"Synthetic class one","class_code":"ASG-1","subject":"Math"}')->>'id')::uuid;
 c2:=(public.class_operation(ia,'CREATE_CLASS','{"name":"Synthetic class two","class_code":"ASG-2","subject":"Math"}')->>'id')::uuid;
 t1:=(public.teacher_operation(ia,'CREATE_TEACHER','{"teacher_code":"ASG-1","full_name":"Synthetic teacher one"}')->>'id')::uuid;
 t2:=(public.teacher_operation(ia,'CREATE_TEACHER','{"teacher_code":"ASG-2","full_name":"Synthetic teacher two"}')->>'id')::uuid;
 p:=jsonb_build_object('class_id',c1,'teacher_id',t1,'effective_from',d,'effective_to',d+10);
 a1:=(public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',p)->>'id')::uuid;
 a2:=(public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',p||jsonb_build_object('class_id',c2))->>'id')::uuid;
 a3:=(public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',p||jsonb_build_object('teacher_id',t2))->>'id')::uuid;
 a4:=(public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',p||jsonb_build_object('effective_from',d+10,'effective_to',null))->>'id')::uuid;
 if (select count(*) from public.class_teacher_assignments)<>4 or exists(select 1 from public.class_teacher_assignments where id=ab) then raise exception 'Many-to-many or isolation failed'; end if;
 begin perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',p); raise exception 'Duplicate allowed'; exception when exclusion_violation then null; end;
 begin perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',p||jsonb_build_object('effective_from',d+5,'effective_to',d+12)); raise exception 'Overlap allowed'; exception when exclusion_violation then null; end;
 begin perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',p||jsonb_build_object('effective_from',d-1)); raise exception 'Past start allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',p||jsonb_build_object('effective_to',d)); raise exception 'Empty new assignment allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',p||'{"effective_from":"2027-02-30"}'); raise exception 'Invalid date accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',p||jsonb_build_object('teacher_id',tb)); raise exception 'Foreign teacher allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',p||jsonb_build_object('class_id',cb)); raise exception 'Foreign class allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_assignment_operation(ib,'ASSIGN_TEACHER',p); raise exception 'Staff write allowed'; exception when insufficient_privilege then null; end;
 begin perform public.teacher_assignment_operation(ia,'REMOVE_TEACHER_ASSIGNMENT',jsonb_build_object('assignment_id',ab,'effective_to',d)); raise exception 'Foreign removal allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_operation(ia,'ARCHIVE_TEACHER',jsonb_build_object('teacher_id',t1)); raise exception 'Assigned teacher archived'; exception when invalid_parameter_value then null; end;
 begin perform public.class_operation(ia,'ARCHIVE_CLASS',jsonb_build_object('class_id',c1)); raise exception 'Assigned class archived'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_assignment_operation(ia,'REMOVE_TEACHER_ASSIGNMENT',jsonb_build_object('assignment_id',a1,'effective_to',d+11)); raise exception 'Extension accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_assignment_operation(ia,'REMOVE_TEACHER_ASSIGNMENT',jsonb_build_object('assignment_id',a1,'effective_to',d-1)); raise exception 'Retroactive removal accepted'; exception when invalid_parameter_value then null; end;
 begin update public.class_teacher_assignments set effective_to=d where id=a1; raise exception 'Direct write allowed'; exception when insufficient_privilege then null; end;
 perform public.teacher_assignment_operation(ia,'REMOVE_TEACHER_ASSIGNMENT',jsonb_build_object('assignment_id',a4,'effective_to',d+10));
 if not exists(select 1 from public.class_teacher_assignments where id=a4 and effective_to=effective_from) then raise exception 'Future cancellation not retained'; end if;
 perform public.teacher_assignment_operation(ia,'REMOVE_TEACHER_ASSIGNMENT',jsonb_build_object('assignment_id',a1,'effective_to',d));
 perform public.teacher_assignment_operation(ia,'REMOVE_TEACHER_ASSIGNMENT',jsonb_build_object('assignment_id',a2,'effective_to',d));
 perform public.teacher_assignment_operation(ia,'REMOVE_TEACHER_ASSIGNMENT',jsonb_build_object('assignment_id',a3,'effective_to',d));
 select count(id) into n from public.audit_events where institute_id=ia and entity_type='class_teacher_assignments';
 perform public.teacher_assignment_operation(ia,'REMOVE_TEACHER_ASSIGNMENT',jsonb_build_object('assignment_id',a1,'effective_to',d));
 if n<>8 or (select count(id) from public.audit_events where institute_id=ia and entity_type='class_teacher_assignments')<>n then raise exception 'Audit or replay failed'; end if;
 perform public.teacher_operation(ia,'ARCHIVE_TEACHER',jsonb_build_object('teacher_id',t1));
 perform public.class_operation(ia,'ARCHIVE_CLASS',jsonb_build_object('class_id',c1));
 if (select count(*) from public.class_teacher_assignments)<>4 then raise exception 'History deleted'; end if;
 begin perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',p||jsonb_build_object('class_id',c2)); raise exception 'Inactive teacher assigned'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',p||jsonb_build_object('teacher_id',t2)); raise exception 'Archived class assigned'; exception when invalid_parameter_value then null; end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.teacher_assignment_operation(ia,'ASSIGN_TEACHER',p); raise exception 'Missing session accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','session_id',sb,'is_anonymous',false)::text,true);
 if (select count(*) from public.class_teacher_assignments)<>1 or not exists(select 1 from public.class_teacher_assignments where id=ab) then raise exception 'Reverse tenant isolation failed'; end if;
end $$;
reset role;
set local role anon;
do $$ begin
 begin perform public.teacher_assignment_operation(gen_random_uuid(),'ASSIGN_TEACHER','{}'); raise exception 'Anonymous execution allowed'; exception when insufficient_privilege then null; end;
 begin perform 1 from public.class_teacher_assignments; raise exception 'Anonymous read allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if not (select relrowsecurity from pg_class where oid='public.class_teacher_assignments'::regclass)
 or has_table_privilege('authenticated','public.class_teacher_assignments','INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
 or has_function_privilege('anon','public.teacher_assignment_operation(uuid,text,jsonb)','EXECUTE')
 or has_function_privilege('anon','app_private.teacher_assignment_operation(uuid,text,jsonb)','EXECUTE')
 or not has_function_privilege('authenticated','public.teacher_assignment_operation(uuid,text,jsonb)','EXECUTE')
 or not has_function_privilege('authenticated','app_private.teacher_assignment_operation(uuid,text,jsonb)','EXECUTE')
 or (select prosecdef from pg_proc where oid='public.teacher_assignment_operation(uuid,text,jsonb)'::regprocedure)
 or not (select prosecdef from pg_proc where oid='app_private.teacher_assignment_operation(uuid,text,jsonb)'::regprocedure)
 then raise exception 'Unexpected assignment privileges'; end if;
end $$;
select 'PER-03.3 teacher assignment assertions completed' as test_result;
rollback;
do $$ begin if exists(select 1 from public.class_teacher_assignments) then raise exception 'Assignment fixtures persisted'; end if; end $$;
select 'PER-03.3 assignment rollback verified' as test_result;
