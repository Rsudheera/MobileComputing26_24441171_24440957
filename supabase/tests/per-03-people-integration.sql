-- Disposable CI only.
begin;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; b uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); sb uuid:=gen_random_uuid(); se uuid:=gen_random_uuid(); ia uuid; ib uuid; ma uuid; me uuid;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 insert into auth.users(id,email,email_confirmed_at) values(b,'integr-b@example.invalid',now()),(e,'integr-e@example.invalid',now());
 insert into auth.sessions(id,user_id) values(sb,b),(se,e);
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('INT-'||gen_random_uuid(),'Synthetic A','Synthetic','a@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('INT-'||gen_random_uuid(),'Synthetic B','Synthetic','b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,a,'OWNER_ADMIN','ACTIVE',now()) returning id into ma;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ib,b,'OWNER_ADMIN','ACTIVE',now());
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,e,'ADMIN_STAFF','ACTIVE',now()) returning id into me;
 insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,me,'ENROLMENT_MANAGE',ma);
 perform set_config('integ.ia',ia::text,true); perform set_config('integ.ib',ib::text,true); perform set_config('integ.b',b::text,true); perform set_config('integ.sb',sb::text,true); perform set_config('integ.e',e::text,true); perform set_config('integ.se',se::text,true); perform set_config('integ.me',me::text,true);
end $$;
set local role authenticated;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; sa uuid:='00000000-0000-0000-0000-000000000002'; b uuid:=current_setting('integ.b')::uuid; e uuid:=current_setting('integ.e')::uuid; ia uuid:=current_setting('integ.ia')::uuid; ib uuid:=current_setting('integ.ib')::uuid; p jsonb; q jsonb; result jsonb; sid uuid; gid uuid; foreign_gid uuid; n bigint; before_students bigint; before_guardians bigint; before_links bigint; before_recipients bigint; before_audits bigint;
begin
 p:='{"student":{"student_code":"INT-1","full_name":"Synthetic learner","phone":"0712345678","email":"learner@example.invalid"},"guardians":[{"guardian":{"full_name":"Synthetic parent","phone":"0771234567"},"relationship_label":"Parent","is_primary":true}],"recipients":[{"purpose":"ATTENDANCE","recipient_type":"GUARDIAN","guardian_index":0,"channel":"SMS","permission_status":"RECORDED","contact_verified":true},{"purpose":"PAYMENT","recipient_type":"STUDENT","channel":"SMS","permission_status":"NOT_REQUIRED","contact_verified":true}]}';
 perform set_config('request.jwt.claim.sub',b::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','session_id',current_setting('integ.sb'),'is_anonymous',false)::text,true);
 result:=public.register_student(ib,p); foreign_gid:=(result->'guardian_ids'->>0)::uuid;
 perform set_config('request.jwt.claim.sub',a::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',sa,'is_anonymous',false)::text,true);
 result:=public.register_student(ia,p); sid:=(result->>'id')::uuid; gid:=(result->'guardian_ids'->>0)::uuid;
 if result->>'operation'<>'REGISTER_STUDENT' or result->'duplicate_warning'->>'possible_duplicate'<>'false' or jsonb_array_length(result->'recipient_ids')<>2 or jsonb_array_length(result->'missing_purposes')<>2 then raise exception 'Registration response failed'; end if;
 if not exists(select 1 from public.student_notification_recipients where student_id=sid and guardian_id=gid and destination='+94771234567' and active and permission_status='RECORDED') then raise exception 'Atomic registration recipient failed'; end if;
 q:=jsonb_build_object('student',jsonb_build_object('student_code','INT-2','full_name','Synthetic sibling','phone','0712345678'),'guardians',jsonb_build_array(jsonb_build_object('guardian_id',gid,'is_primary',true)),'recipients','[]'::jsonb);
 result:=public.register_student(ia,q);
 if result->'duplicate_warning'->>'phone_match'<>'true' or jsonb_array_length(result->'missing_purposes')<>4 or (select count(*) from public.guardians)<>1 or (select count(*) from public.student_guardians where guardian_id=gid and active)<>2 then raise exception 'Shared guardian/duplicate failed'; end if;
 result:=public.student_directory(ia,'','ACTIVE',null,1);
 if jsonb_array_length(result->'items')<>1 or result->>'has_more'<>'true' or result->>'next_after_code'<>'INT-1' or result->'items'->0->'duplicate_warning'->>'matching_count'<>'1' or result->'items'->0->>'active_guardian_count'<>'1' or result->'items'->0->'primary_guardian'->>'id'<>gid::text or jsonb_array_length(result->'items'->0->'configured_purposes')<>2 then raise exception 'First directory page or summary failed %',result; end if;
 result:=public.student_directory(ia,'','ACTIVE','INT-1',1);
 if result->>'has_more'<>'false' or result->'items'->0->>'student_code'<>'INT-2' or result->'next_after_code'<>'null'::jsonb then raise exception 'Next page failed'; end if;
 if jsonb_array_length(public.student_directory(ia,'sibling','ACTIVE',null,50)->'items')<>1 or jsonb_array_length(public.student_directory(ia,'','ARCHIVED',null,50)->'items')<>0 then raise exception 'Directory filter failed'; end if;
 begin perform public.student_directory(ia,'','ALL',null,101); raise exception 'Oversized page accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.student_directory(ib); raise exception 'Foreign directory allowed'; exception when insufficient_privilege then null; end;
 select count(*) into before_students from public.students; select count(*) into before_guardians from public.guardians; select count(*) into before_links from public.student_guardians; select count(*) into before_recipients from public.student_notification_recipients; select count(id) into before_audits from public.audit_events where institute_id=ia;
 q:=jsonb_set(p,'{student,student_code}','"INT-FAIL"');
 -- The first recipient succeeds, the final one fails. No partial rows or audit survive.
 begin perform public.register_student(ia,jsonb_set(q,'{recipients,1,contact_verified}','false')); raise exception 'Invalid late recipient accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.register_student(ia,jsonb_set(q,'{recipients,0,guardian_index}','5')); raise exception 'Bad index accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.register_student(ia,jsonb_set(q,'{recipients,1,purpose}','"ATTENDANCE"')); raise exception 'Duplicate purpose accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.register_student(ia,jsonb_set(q,'{guardians}',jsonb_build_array(jsonb_build_object('guardian_id',foreign_gid)))); raise exception 'Foreign guardian accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.register_student(ia,jsonb_set(q,'{guardians,0,guardian,phone}','null')); raise exception 'Missing guardian phone accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.register_student(ia,p); raise exception 'Duplicate code accepted'; exception when unique_violation then null; end;
 if (select count(*) from public.students)<>before_students or (select count(*) from public.guardians)<>before_guardians or (select count(*) from public.student_guardians)<>before_links or (select count(*) from public.student_notification_recipients)<>before_recipients or (select count(id) from public.audit_events where institute_id=ia)<>before_audits then raise exception 'Atomic rollback failed'; end if;
 perform set_config('request.jwt.claim.sub',e::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',e,'role','authenticated','session_id',current_setting('integ.se'),'is_anonymous',false)::text,true);
 result:=public.student_directory(ia,'INT-1');
 if result->>'recipient_summary_authorized'<>'false' or result->'items'->0->'configured_purposes'<>'null'::jsonb or result->'items'->0->>'active_guardian_count'<>'1' then raise exception 'Staff summary leak or missing guardian'; end if;
 begin perform public.register_student(ia,q); raise exception 'Unauthorized recipient registration allowed'; exception when insufficient_privilege then null; end;
 q:=jsonb_build_object('student',jsonb_build_object('student_code','INT-3','full_name','Synthetic third'),'guardians',jsonb_build_array(jsonb_build_object('guardian_id',gid)),'recipients','[]'::jsonb);
 result:=public.register_student(ia,q);
 if jsonb_array_length(result->'missing_purposes')<>4 then raise exception 'Enrolment-only registration failed'; end if;
 perform set_config('request.jwt.claim.sub',a::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.register_student(ia,jsonb_set(q,'{student,student_code}','"INT-SESSION"')); raise exception 'Missing live session accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
delete from public.membership_permissions where membership_id=current_setting('integ.me')::uuid and permission_code='ENROLMENT_MANAGE';
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub',current_setting('integ.e'),true); perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('integ.e'),'role','authenticated','session_id',current_setting('integ.se'),'is_anonymous',false)::text,true);
 begin perform public.student_directory(current_setting('integ.ia')::uuid); raise exception 'Revoked directory allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if has_function_privilege('anon','public.register_student(uuid,jsonb)','EXECUTE') or has_function_privilege('anon','public.student_directory(uuid,text,text,text,integer)','EXECUTE') or (select prosecdef from pg_proc where oid='public.register_student(uuid,jsonb)'::regprocedure) or (select prosecdef from pg_proc where oid='public.student_directory(uuid,text,text,text,integer)'::regprocedure) then raise exception 'Unexpected RPC grants'; end if;
end $$;
select 'PER-03.7 integration assertions completed' as test_result;
rollback;
do $$ begin if exists(select 1 from public.students) or exists(select 1 from public.guardians) or exists(select 1 from public.student_guardians) or exists(select 1 from public.student_notification_recipients) then raise exception 'Integration fixtures persisted'; end if; end $$;
