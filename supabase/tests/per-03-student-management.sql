-- PER-03.5 rollback-only synthetic test in disposable CI.
begin;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; b uuid:=gen_random_uuid(); s uuid:=gen_random_uuid();
 sb uuid:=gen_random_uuid(); ss uuid:=gen_random_uuid(); ia uuid; ib uuid; ma uuid; ms uuid;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 insert into auth.users(id,email,email_confirmed_at) values(b,'student-b@example.invalid',now()),(s,'student-staff@example.invalid',now());
 insert into auth.sessions(id,user_id) values(sb,b),(ss,s);
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('STU-'||gen_random_uuid(),'Synthetic students A','Synthetic','a@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('STU-'||gen_random_uuid(),'Synthetic students B','Synthetic','b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,a,'OWNER_ADMIN','ACTIVE',now()) returning id into ma;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,s,'ADMIN_STAFF','ACTIVE',now()) returning id into ms;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ib,b,'OWNER_ADMIN','ACTIVE',now());
 insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,ms,'ENROLMENT_MANAGE',ma);
 perform set_config('stu.ia',ia::text,true); perform set_config('stu.ib',ib::text,true);
 perform set_config('stu.b',b::text,true); perform set_config('stu.s',s::text,true);
 perform set_config('stu.sb',sb::text,true); perform set_config('stu.ss',ss::text,true); perform set_config('stu.ms',ms::text,true);
end $$;
set local role authenticated;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; sa uuid:='00000000-0000-0000-0000-000000000002';
 b uuid:=current_setting('stu.b')::uuid; s uuid:=current_setting('stu.s')::uuid;
 ia uuid:=current_setting('stu.ia')::uuid; ib uuid:=current_setting('stu.ib')::uuid;
 sb uuid:=current_setting('stu.sb')::uuid; ss uuid:=current_setting('stu.ss')::uuid;
 p jsonb:='{"student_code":" stu-1 ","full_name":" Synthetic Learner ","phone":"071 234-5678","email":" Learner@example.invalid "}';
 res jsonb; id1 uuid; id2 uuid; id3 uuid; idb uuid; n bigint;
begin
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','session_id',sb,'is_anonymous',false)::text,true);
 res:=public.student_operation(ib,'CREATE_STUDENT',p); idb:=(res->>'id')::uuid;
 if res->'duplicate_warning'->>'possible_duplicate'<>'false' then raise exception 'Unexpected B warning'; end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',sa,'is_anonymous',false)::text,true);
 res:=public.student_operation(ia,'CREATE_STUDENT',p); id1:=(res->>'id')::uuid;
 if res->'duplicate_warning'->>'possible_duplicate'<>'false' or not exists(select 1 from public.students where id=id1 and student_code='STU-1' and full_name='Synthetic Learner' and phone_e164='+94712345678' and email='Learner@example.invalid' and active) then raise exception 'Normalization or tenant duplicate isolation failed'; end if;
 res:=public.student_operation(ia,'CREATE_STUDENT',p||'{"student_code":"STU-2","full_name":"Synthetic Sibling","phone":"0094712345678","email":null}');
 id2:=(res->>'id')::uuid;
 if res->'duplicate_warning'->>'phone_match'<>'true' or res->'duplicate_warning'->>'matching_count'<>'1' or res->'duplicate_warning'->>'name_match'<>'false' then raise exception 'Shared phone not flagged correctly'; end if;
 res:=public.student_operation(ia,'CREATE_STUDENT',p||'{"student_code":"STU-3","full_name":"synthetic learner","phone":null,"email":"learner@example.invalid"}');
 id3:=(res->>'id')::uuid;
 if res->'duplicate_warning'->>'name_match'<>'true' or res->'duplicate_warning'->>'email_match'<>'true' or res->'duplicate_warning'->>'matching_count'<>'1' then raise exception 'Case folded warning or distinct count failed'; end if;
 begin perform public.student_operation(ia,'CREATE_STUDENT',p); raise exception 'Duplicate code accepted'; exception when unique_violation then null; end;
 begin perform public.student_operation(ia,'CREATE_STUDENT',p||'{"student_code":"BAD","phone":"071234567"}'); raise exception 'Invalid phone accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.student_operation(ia,'CREATE_STUDENT',p||'{"student_code":"BAD","email":"bad@"}'); raise exception 'Invalid email accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.student_operation(ia,'CREATE_STUDENT',p||'{"student_code":"BAD","full_name":" " }'); raise exception 'Blank name accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.student_operation(ia,'CREATE_STUDENT',p||'{"student_code":123}'); raise exception 'Numeric code accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.student_operation(ia,'CREATE_STUDENT',p||'{"active":false}'); raise exception 'Active payload accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.student_operation(ia,'ARCHIVE_STUDENT',jsonb_build_object('student_id',idb)); raise exception 'Foreign archive accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.student_operation(ib,'CREATE_STUDENT',p); raise exception 'Foreign create accepted'; exception when insufficient_privilege then null; end;
 if exists(select 1 from public.students where id=idb) then raise exception 'Foreign student read'; end if;
 begin update public.students set active=false where id=id1; raise exception 'Direct write allowed'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',s::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',s,'role','authenticated','session_id',ss,'is_anonymous',false)::text,true);
 res:=public.student_operation(ia,'UPDATE_STUDENT',jsonb_build_object('student_id',id2,'student_code','STU-2','full_name','Independent synthetic','phone','+44 20 7946 0000'));
 if res->'duplicate_warning'->>'possible_duplicate'<>'false' or not exists(select 1 from public.students where id=id2 and phone_e164='+442079460000' and email is null) then raise exception 'Staff update or self exclusion failed'; end if;
 begin perform public.student_operation(ia,'ARCHIVE_STUDENT',jsonb_build_object('student_id',id2)); raise exception 'Staff archive accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',sa,'is_anonymous',false)::text,true);
 perform public.student_operation(ia,'ARCHIVE_STUDENT',jsonb_build_object('student_id',id1));
 select count(id) into n from public.audit_events where institute_id=ia and entity_type='students';
 perform public.student_operation(ia,'ARCHIVE_STUDENT',jsonb_build_object('student_id',id1));
 if n<>5 or (select count(id) from public.audit_events where institute_id=ia and entity_type='students')<>n then raise exception 'Audit/replay failed'; end if;
 if not exists(select 1 from public.students where id=id1 and not active) then raise exception 'Archive history lost'; end if;
 begin perform public.student_operation(ia,'UPDATE_STUDENT',p||jsonb_build_object('student_id',id1)); raise exception 'Archived update accepted'; exception when invalid_parameter_value then null; end;
 res:=public.student_operation(ia,'UPDATE_STUDENT',jsonb_build_object('student_id',id3,'student_code','STU-3','full_name','Synthetic learner'));
 if res->'duplicate_warning'->>'name_match'<>'true' or res->'duplicate_warning'->>'matching_count'<>'1' then raise exception 'Archived duplicate flag or self exclusion failed'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.student_operation(ia,'CREATE_STUDENT',p); raise exception 'Missing session accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
delete from public.membership_permissions where membership_id=current_setting('stu.ms')::uuid and permission_code='ENROLMENT_MANAGE';
set local role authenticated;
do $$
declare s uuid:=current_setting('stu.s')::uuid; ia uuid:=current_setting('stu.ia')::uuid;
begin
 perform set_config('request.jwt.claim.sub',s::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',s,'role','authenticated','session_id',current_setting('stu.ss'),'is_anonymous',false)::text,true);
 if exists(select 1 from public.students) then raise exception 'Revoked staff can read'; end if;
 begin perform public.student_operation(ia,'CREATE_STUDENT','{"student_code":"DENY","full_name":"Synthetic denied"}'); raise exception 'Revoked staff can write'; exception when insufficient_privilege then null; end;
end $$;
reset role;
set local role anon;
do $$ begin
 begin perform 1 from public.students; raise exception 'Anonymous read accepted'; exception when insufficient_privilege then null; end;
 begin perform public.student_operation(gen_random_uuid(),'CREATE_STUDENT','{}'); raise exception 'Anonymous RPC accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if (select count(*) from public.students)<>4 or (select count(*) from public.audit_events where entity_type='students')<>7 then raise exception 'Unexpected record count'; end if;
 if exists(select 1 from public.audit_events where entity_type='students' and (coalesce(before_data::text,'')||coalesce(after_data::text,'')) ~ 'example[.]invalid|94712345678|442079460000|Synthetic Learner') then raise exception 'Raw personal data copied to audit'; end if;
 if not (select relrowsecurity from pg_class where oid='public.students'::regclass)
 or has_table_privilege('authenticated','public.students','INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
 or has_function_privilege('anon','public.student_operation(uuid,text,jsonb)','EXECUTE')
 or has_function_privilege('anon','app_private.student_operation(uuid,text,jsonb)','EXECUTE')
 or not has_function_privilege('authenticated','public.student_operation(uuid,text,jsonb)','EXECUTE')
 or (select prosecdef from pg_proc where oid='public.student_operation(uuid,text,jsonb)'::regprocedure)
 or not (select prosecdef from pg_proc where oid='app_private.student_operation(uuid,text,jsonb)'::regprocedure)
 then raise exception 'Unexpected student permissions'; end if;
end $$;
select 'PER-03.5 student management assertions completed' as test_result;
rollback;
do $$ begin if exists(select 1 from public.students) then raise exception 'Student fixtures persisted'; end if; end $$;
select 'PER-03.5 student rollback verified' as test_result;
