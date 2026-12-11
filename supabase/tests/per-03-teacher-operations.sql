-- PER-03.2 isolated CI regression. Simulated claims, never hosted Auth.
begin;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001';
 b uuid:=gen_random_uuid(); sid_b uuid:=gen_random_uuid(); expired_sid uuid:=gen_random_uuid();
 ia uuid; ib uuid; ic uuid; actor_a uuid; foreign_teacher uuid;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI-only teacher operation regression'; end if;
 insert into auth.users(id,email,email_confirmed_at) values(b,'teacher-api-owner-b@example.invalid',now());
 insert into auth.sessions(id,user_id) values(sid_b,b);
 insert into auth.sessions(id,user_id,not_after) values(expired_sid,a,now()-interval '1 minute');
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('TAPI-'||gen_random_uuid(),'Synthetic Teacher API A','Synthetic','a@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('TAPI-'||gen_random_uuid(),'Synthetic Teacher API B','Synthetic','b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at,status)
 values('TAPI-'||gen_random_uuid(),'Synthetic Teacher API Suspended','Synthetic','c@example.invalid','+94700000000','Synthetic',now(),now(),'SUSPENDED') returning id into ic;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at)
 values(ia,a,'OWNER_ADMIN','ACTIVE',now()) returning id into actor_a;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at)
 values(ib,b,'OWNER_ADMIN','ACTIVE',now()),(ib,a,'ADMIN_STAFF','ACTIVE',now()),(ic,a,'OWNER_ADMIN','ACTIVE',now());
 perform set_config('tapi.a',a::text,true); perform set_config('tapi.b',b::text,true);
 perform set_config('tapi.sid_b',sid_b::text,true); perform set_config('tapi.expired',expired_sid::text,true);
 perform set_config('tapi.ia',ia::text,true); perform set_config('tapi.ib',ib::text,true);
 perform set_config('tapi.ic',ic::text,true); perform set_config('tapi.actor',actor_a::text,true);
end $$;
set local role authenticated;
do $$
declare a uuid:=current_setting('tapi.a')::uuid; b uuid:=current_setting('tapi.b')::uuid;
 sid_a uuid:='00000000-0000-0000-0000-000000000002';
 sid_b uuid:=current_setting('tapi.sid_b')::uuid;
 ia uuid:=current_setting('tapi.ia')::uuid; ib uuid:=current_setting('tapi.ib')::uuid; ic uuid:=current_setting('tapi.ic')::uuid;
 tid uuid; foreign_tid uuid; second_tid uuid; result jsonb; saved_audits bigint;
 input jsonb:='{"teacher_code":" t-001 ","full_name":" Synthetic Teacher A ","phone":"071 234-5678","email":" teacher@example.invalid ","subjects":[" Mathematics ","Science"]}';
 update_input jsonb;
begin
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','session_id',sid_b,'is_anonymous',false)::text,true);
 result:=public.teacher_operation(ib,'CREATE_TEACHER',input);
 foreign_tid:=(result->>'id')::uuid;
 if result->>'operation'<>'CREATE_TEACHER' or not exists(select 1 from public.teachers where id=foreign_tid and institute_id=ib and teacher_code='T-001') then raise exception 'Owner B create failed'; end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',sid_a,'is_anonymous',false)::text,true);
 result:=public.teacher_operation(ia,'CREATE_TEACHER',input); tid:=(result->>'id')::uuid;
 if result->>'operation'<>'CREATE_TEACHER' or not exists(select 1 from public.teachers where id=tid and institute_id=ia and teacher_code='T-001' and full_name='Synthetic Teacher A' and phone_e164='+94712345678' and email='teacher@example.invalid' and subjects=array['Mathematics','Science'] and active and created_at=updated_at) then raise exception 'Teacher normalization or creation failed'; end if;
 if exists(select 1 from public.teachers where id=foreign_tid) then raise exception 'Foreign teacher readable'; end if;
 -- Shared telephone numbers are permitted; codes unique per institute.
 second_tid:=(public.teacher_operation(ia,'CREATE_TEACHER','{"teacher_code":"T-002","full_name":"Synthetic shared phone","phone":"0094712345678"}')->>'id')::uuid;
 if not exists(select 1 from public.teachers where id=second_tid and phone_e164='+94712345678' and email is null and subjects is null) then raise exception 'Shared phone or optional fields failed'; end if;
 begin perform public.teacher_operation(ia,'CREATE_TEACHER',input); raise exception 'Duplicate code accepted'; exception when unique_violation then null; end;
 begin perform public.teacher_operation(ib,'CREATE_TEACHER',input); raise exception 'Staff write allowed'; exception when insufficient_privilege then null; end;
 begin perform public.teacher_operation(ic,'CREATE_TEACHER',input); raise exception 'Suspended institute write allowed'; exception when insufficient_privilege then null; end;
 begin perform public.teacher_operation(gen_random_uuid(),'CREATE_TEACHER',input); raise exception 'Nonmember write allowed'; exception when insufficient_privilege then null; end;
 begin perform public.teacher_operation(ia,'ARCHIVE_TEACHER',jsonb_build_object('teacher_id',foreign_tid)); raise exception 'Foreign teacher archived'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_operation(ia,'UPDATE_TEACHER',input||jsonb_build_object('teacher_id',foreign_tid)); raise exception 'Foreign teacher updated'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_operation(ia,'CREATE_TEACHER',input||'{"active":false}'); raise exception 'Client status accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_operation(ia,'CREATE_TEACHER',input||'{"teacher_code":123}'); raise exception 'Numeric code accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_operation(ia,'CREATE_TEACHER',input||'{"full_name":" " }'); raise exception 'Blank name accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_operation(ia,'CREATE_TEACHER',input||'{"phone":"071234567"}'); raise exception 'Invalid local phone accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_operation(ia,'CREATE_TEACHER',input||'{"phone":"+9471234567"}'); raise exception 'Invalid international Sri Lankan phone accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_operation(ia,'CREATE_TEACHER',input||'{"phone":"0712345678 ext 2"}'); raise exception 'Phone extension accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_operation(ia,'CREATE_TEACHER',input||'{"email":"bad@"}'); raise exception 'Malformed email accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_operation(ia,'CREATE_TEACHER',input||'{"subjects":["Math",null]}'); raise exception 'Null subject accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_operation(ia,'CREATE_TEACHER',input||'{"subjects":[" "]}'); raise exception 'Blank subject accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_operation(ia,'CREATE_TEACHER',input||jsonb_build_object('subjects',(select jsonb_agg('Math'::text) from generate_series(1,31)))); raise exception 'Oversized subjects accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_operation(ia,'ARCHIVE_TEACHER','{"teacher_id":"bad"}'); raise exception 'Malformed identifier accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.teacher_operation(ia,'DELETE_TEACHER',jsonb_build_object('teacher_id',tid)); raise exception 'Unsupported operation accepted'; exception when invalid_parameter_value then null; end;
 begin update public.teachers set active=false where id=tid; raise exception 'Direct update allowed'; exception when insufficient_privilege then null; end;
 update_input:=jsonb_build_object('teacher_id',tid,'teacher_code','t-003','full_name','Synthetic updated','phone','+44 20 7946 0000','subjects',jsonb_build_array('Physics'));
 result:=public.teacher_operation(ia,'UPDATE_TEACHER',update_input);
 if result->>'id'<>tid::text or not exists(select 1 from public.teachers where id=tid and teacher_code='T-003' and full_name='Synthetic updated' and phone_e164='+442079460000' and email is null and subjects=array['Physics'] and updated_at>created_at) then raise exception 'Teacher update failed'; end if;
 begin perform public.teacher_operation(ia,'UPDATE_TEACHER',update_input||'{"teacher_code":"T-002"}'); raise exception 'Update duplicate allowed'; exception when unique_violation then null; end;
 if not exists(select 1 from public.teachers where id=tid and teacher_code='T-003') then raise exception 'Failed update mutated row'; end if;
 perform public.teacher_operation(ia,'ARCHIVE_TEACHER',jsonb_build_object('teacher_id',tid));
 select count(id) into saved_audits from public.audit_events where institute_id=ia;
 if saved_audits<>4 then raise exception 'Unexpected successful audit count %',saved_audits; end if;
 perform public.teacher_operation(ia,'ARCHIVE_TEACHER',jsonb_build_object('teacher_id',tid));
 if not exists(select 1 from public.teachers where id=tid and not active) or (select count(id) from public.audit_events where institute_id=ia)<>saved_audits then raise exception 'Archive history or replay failed'; end if;
 begin perform public.teacher_operation(ia,'UPDATE_TEACHER',update_input); raise exception 'Archived teacher update allowed'; exception when invalid_parameter_value then null; end;
 -- Check live session denial and no anonymous-claim authorization.
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',sid_b,'is_anonymous',false)::text,true);
 begin perform public.teacher_operation(ia,'CREATE_TEACHER',input); raise exception 'Other user session accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',current_setting('tapi.expired'),'is_anonymous',false)::text,true);
 begin perform public.teacher_operation(ia,'CREATE_TEACHER',input); raise exception 'Expired session accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.teacher_operation(ia,'CREATE_TEACHER',input); raise exception 'Missing session accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',sid_a,'is_anonymous',true)::text,true);
 begin perform public.teacher_operation(ia,'CREATE_TEACHER',input); raise exception 'Anonymous claim accepted'; exception when insufficient_privilege then null; end;
 perform set_config('tapi.tid',tid::text,true);
end $$;
reset role;
set local role anon;
do $$ begin
 begin perform public.teacher_operation(gen_random_uuid(),'CREATE_TEACHER','{}'); raise exception 'Anonymous RPC execution allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$
declare ia uuid:=current_setting('tapi.ia')::uuid; actor_a uuid:=current_setting('tapi.actor')::uuid; tid uuid:=current_setting('tapi.tid')::uuid;
begin
 if (select count(*) from public.teachers)<>3 or (select count(*) from public.audit_events where entity_type='teachers')<>5 then raise exception 'Unexpected mutation or audit count'; end if;
 if exists(select 1 from public.audit_events where institute_id=ia and entity_type='teachers' and actor_membership_id<>actor_a) then raise exception 'Audit actor wrong'; end if;
 if not exists(select 1 from public.audit_events where entity_id=tid and action='UPDATE_TEACHER' and after_data->>'phone_changed'='true' and after_data->>'email_changed'='true') then raise exception 'Audit change indicators missing'; end if;
 if exists(select 1 from public.audit_events where entity_type='teachers' and (coalesce(before_data::text,'')||coalesce(after_data::text,'')) ~ 'example[.]invalid|94712345678|442079460000|Synthetic updated|Synthetic Teacher') then raise exception 'Raw personal data copied to audit'; end if;
 if has_function_privilege('anon','public.teacher_operation(uuid,text,jsonb)','EXECUTE') or has_function_privilege('anon','app_private.teacher_operation(uuid,text,jsonb)','EXECUTE')
 or not has_function_privilege('authenticated','public.teacher_operation(uuid,text,jsonb)','EXECUTE') or not has_function_privilege('authenticated','app_private.teacher_operation(uuid,text,jsonb)','EXECUTE')
 or (select prosecdef from pg_proc where oid='public.teacher_operation(uuid,text,jsonb)'::regprocedure)
 or not (select prosecdef from pg_proc where oid='app_private.teacher_operation(uuid,text,jsonb)'::regprocedure)
 or has_table_privilege('authenticated','public.teachers','INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
 or not (select relrowsecurity from pg_class where oid='public.teachers'::regclass) then raise exception 'Unexpected teacher RPC privileges'; end if;
end $$;
select 'PER-03.2 teacher operation assertions completed' as test_result;
rollback;
do $$ begin if exists(select 1 from public.teachers) then raise exception 'Teacher fixtures persisted'; end if; end $$;
select 'PER-03.2 teacher operation rollback verified' as test_result;
