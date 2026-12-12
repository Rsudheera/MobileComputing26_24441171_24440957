-- ENR-02.2 disposable rollback-only roster regression.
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
 d date; c1 uuid; c2 uuid; cb uuid; s1 uuid; s2 uuid; foreign_student uuid; e1 uuid; e2 uuid; e3 uuid; e4 uuid; e5 uuid; res jsonb; cur jsonb; p jsonb; first_id text;
 hist uuid:=current_setting('enr.hist')::uuid; hs uuid:=current_setting('enr.histstudent')::uuid; hc uuid:=current_setting('enr.histclass')::uuid;
begin
 perform set_config('request.jwt.claim.sub',b::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','session_id',current_setting('enr.sb'),'is_anonymous',false)::text,true);
 d:=(now() at time zone 'Asia/Colombo')::date;
 cb:=(public.class_operation(ib,'CREATE_CLASS','{"name":"Foreign class","class_code":"ROSTER-1","subject":"Math"}')->>'id')::uuid;
 foreign_student:=(public.student_operation(ib,'CREATE_STUDENT','{"student_code":"ROSTER-1","full_name":"Synthetic foreign"}')->>'id')::uuid;
 perform public.enrolment_operation(ib,'CREATE_ENROLMENT',jsonb_build_object('student_id',foreign_student,'class_id',cb,'start_date',d));
 perform set_config('request.jwt.claim.sub',a::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',sa,'is_anonymous',false)::text,true);
 c1:=(public.class_operation(ia,'CREATE_CLASS','{"name":"Math class","class_code":"ROSTER-1","subject":"Math"}')->>'id')::uuid;
 c2:=(public.class_operation(ia,'CREATE_CLASS','{"name":"Science class","class_code":"ROSTER-2","subject":"Science"}')->>'id')::uuid;
 s1:=(public.student_operation(ia,'CREATE_STUDENT','{"student_code":"ROSTER-1","full_name":"Synthetic Alpha"}')->>'id')::uuid;
 s2:=(public.student_operation(ia,'CREATE_STUDENT','{"student_code":"ROSTER-2","full_name":"Synthetic Beta"}')->>'id')::uuid;
 p:=jsonb_build_object('student_id',s1,'class_id',c1,'start_date',d,'end_date',d+10);
 e1:=(public.enrolment_operation(ia,'CREATE_ENROLMENT',p)->>'id')::uuid;
 e2:=(public.enrolment_operation(ia,'CREATE_ENROLMENT',p||jsonb_build_object('class_id',c2))->>'id')::uuid;
 e3:=(public.enrolment_operation(ia,'CREATE_ENROLMENT',p||jsonb_build_object('student_id',s2))->>'id')::uuid;
 e4:=(public.enrolment_operation(ia,'CREATE_ENROLMENT',p||jsonb_build_object('start_date',d+10,'end_date',null))->>'id')::uuid;
 e5:=(public.enrolment_operation(ia,'CREATE_ENROLMENT',p||jsonb_build_object('student_id',s2,'class_id',c2,'start_date',d+10,'end_date',null))->>'id')::uuid;
 perform public.enrolment_operation(ia,'WITHDRAW_ENROLMENT',jsonb_build_object('enrolment_id',e1,'end_date',d+5));
 perform public.enrolment_operation(ia,'WITHDRAW_ENROLMENT',jsonb_build_object('enrolment_id',e5,'end_date',d+10));
 res:=public.class_roster(ia,c1,null,'',null,1);
 if res->>'as_of'<>d::text or res->>'has_more'<>'true' or res->>'next_after_code'<>'ROSTER-1' or jsonb_array_length(res->'items')<>1 or res->'items'->0->>'enrolment_id'<>e1::text or res->'items'->0->>'status'<>'WITHDRAWN' or (res->'items'->0)?'phone_e164' then raise exception 'Roster first page failed %',res; end if;
 res:=public.class_roster(ia,c1,d,'','ROSTER-1',1);
 if res->>'has_more'<>'false' or res->'next_after_code'<>'null'::jsonb or res->'items'->0->>'student_id'<>s2::text then raise exception 'Roster cursor failed'; end if;
 if jsonb_array_length(public.class_roster(ia,c1,d,'beta')->'items')<>1 or jsonb_array_length(public.class_roster(ia,c2,d)->'items')<>1 or jsonb_array_length(public.class_roster(ia,c1,d+5)->'items')<>1 or jsonb_array_length(public.class_roster(ia,c1,d+10)->'items')<>1 or jsonb_array_length(public.class_roster(ia,c2,d+10)->'items')<>0 then raise exception 'Roster search or effective date boundary failed'; end if;
 res:=public.student_enrolment_history(ia,s1,d,'ALL',null,null,1);
 if res->>'has_more'<>'true' or res->'items'->0->>'id'<>e4::text or res->'items'->0->>'coverage'<>'UPCOMING' then raise exception 'History first page failed %',res; end if;
 cur:=res->'next_cursor';
 res:=public.student_enrolment_history(ia,s1,d,'ALL',(cur->>'after_start_date')::date,(cur->>'after_id')::uuid,1);
 first_id:=res->'items'->0->>'id'; cur:=res->'next_cursor';
 res:=public.student_enrolment_history(ia,s1,d,'ALL',(cur->>'after_start_date')::date,(cur->>'after_id')::uuid,1);
 if res->>'has_more'<>'false' or res->'items'->0->>'id'=first_id or res->'next_cursor'<>'null'::jsonb then raise exception 'History tie cursor failed'; end if;
 res:=public.student_enrolment_history(ia,s1,d,'CURRENT');
 if jsonb_array_length(res->'items')<>2 or not exists(select 1 from jsonb_array_elements(res->'items') x where x->>'id'=e1::text and x->>'status'='WITHDRAWN' and x->>'coverage'='CURRENT') then raise exception 'Current coverage incorrect'; end if;
 res:=public.student_enrolment_history(ia,s1,d+5,'HISTORICAL');
 if jsonb_array_length(res->'items')<>1 or res->'items'->0->>'id'<>e1::text then raise exception 'Historical cutoff wrong'; end if;
 res:=public.student_enrolment_history(ia,s2,d,'CANCELLED');
 if jsonb_array_length(res->'items')<>1 or res->'items'->0->>'id'<>e5::text then raise exception 'Cancelled history missing'; end if;
 res:=public.student_directory(ia,'ROSTER-1');
 if res->>'enrolment_as_of'<>d::text or res->'items'->0->>'current_class_count'<>'2' or res->'items'->0->>'upcoming_class_count'<>'1' then raise exception 'Directory counts wrong %',res; end if;
 res:=public.student_directory(ia,'ROSTER-2');
 if res->'items'->0->>'current_class_count'<>'1' or res->'items'->0->>'upcoming_class_count'<>'0' then raise exception 'Cancelled future counted'; end if;
 perform public.enrolment_operation(ia,'COMPLETE_ENROLMENT',jsonb_build_object('enrolment_id',hist,'end_date',d-1));
 perform public.student_operation(ia,'ARCHIVE_STUDENT',jsonb_build_object('student_id',hs));
 perform public.class_operation(ia,'ARCHIVE_CLASS',jsonb_build_object('class_id',hc));
 res:=public.class_roster(ia,hc,d-5);
 if res->'class'->>'archived'<>'true' or res->'items'->0->>'student_active'<>'false' or res->'items'->0->>'status'<>'COMPLETED' then raise exception 'Archived historical roster missing %',res; end if;
 if jsonb_array_length(public.class_roster(ia,hc,d)->'items')<>0 then raise exception 'Expired roster wrong'; end if;
 begin perform public.class_roster(ia,cb,d); raise exception 'Foreign class allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.student_enrolment_history(ia,foreign_student,d); raise exception 'Foreign student allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.class_roster(ib,cb,d); raise exception 'Foreign tenant allowed'; exception when insufficient_privilege then null; end;
 begin perform public.class_roster(ia,c1,d,'',null,101); raise exception 'Oversized roster allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.student_enrolment_history(ia,s1,d,'BAD'); raise exception 'Invalid filter allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.student_enrolment_history(ia,s1,d,'ALL',d,null); raise exception 'Partial cursor allowed'; exception when invalid_parameter_value then null; end;
 perform set_config('request.jwt.claim.sub',s::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',s,'role','authenticated','session_id',current_setting('enr.ss'),'is_anonymous',false)::text,true);
 res:=public.student_directory(ia,'ROSTER-1');
 if res->'items'->0->>'current_class_count'<>'2' or res->'items'->0->'configured_purposes'<>'null'::jsonb or jsonb_array_length(public.class_roster(ia,c1,d)->'items')<>2 or jsonb_array_length(public.student_enrolment_history(ia,s1,d,'CURRENT')->'items')<>2 then raise exception 'Delegated staff read failed'; end if;
 perform set_config('enr.testclass',c1::text,true); perform set_config('enr.teststudent',s1::text,true);
end $$;
reset role;
delete from public.membership_permissions where membership_id=current_setting('enr.ms')::uuid and permission_code='ENROLMENT_MANAGE';
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub',current_setting('enr.s'),true); perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('enr.s'),'role','authenticated','session_id',current_setting('enr.ss'),'is_anonymous',false)::text,true);
 begin perform public.class_roster(current_setting('enr.ia')::uuid,current_setting('enr.testclass')::uuid); raise exception 'Revoked roster allowed'; exception when insufficient_privilege then null; end;
 begin perform public.student_enrolment_history(current_setting('enr.ia')::uuid,current_setting('enr.teststudent')::uuid); raise exception 'Revoked history allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if has_function_privilege('anon','public.class_roster(uuid,uuid,date,text,text,integer)','EXECUTE') or has_function_privilege('anon','public.student_enrolment_history(uuid,uuid,date,text,date,uuid,integer)','EXECUTE') or (select prosecdef from pg_proc where oid='public.class_roster(uuid,uuid,date,text,text,integer)'::regprocedure) or (select prosecdef from pg_proc where oid='public.student_enrolment_history(uuid,uuid,date,text,date,uuid,integer)'::regprocedure) or has_function_privilege('anon','public.student_directory(uuid,text,text,text,integer)','EXECUTE') then raise exception 'Unexpected grants'; end if;
end $$;
select 'ENR-02.2 roster and directory assertions completed' as test_result;
rollback;
do $$ begin if exists(select 1 from public.enrolments) then raise exception 'Roster fixtures persisted'; end if; end $$;
