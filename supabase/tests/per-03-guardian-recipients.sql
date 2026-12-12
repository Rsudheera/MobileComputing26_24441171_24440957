-- PER-03.6 disposable SQL CI regression, never execute on hosted data.
begin;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; b uuid:=gen_random_uuid(); e uuid:=gen_random_uuid(); v uuid:=gen_random_uuid(); sb uuid:=gen_random_uuid(); se uuid:=gen_random_uuid(); sv uuid:=gen_random_uuid(); ia uuid; ib uuid; ma uuid; me uuid; mv uuid;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 insert into auth.users(id,email,email_confirmed_at) values(b,'guard-b@example.invalid',now()),(e,'guard-e@example.invalid',now()),(v,'guard-v@example.invalid',now());
 insert into auth.sessions(id,user_id) values(sb,b),(se,e),(sv,v);
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('GRD-'||gen_random_uuid(),'Synthetic guardians A','Synthetic','a@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('GRD-'||gen_random_uuid(),'Synthetic guardians B','Synthetic','b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,a,'OWNER_ADMIN','ACTIVE',now()) returning id into ma;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ib,b,'OWNER_ADMIN','ACTIVE',now());
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,e,'ADMIN_STAFF','ACTIVE',now()) returning id into me;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,v,'ADMIN_STAFF','ACTIVE',now()) returning id into mv;
 insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,me,'ENROLMENT_MANAGE',ma),(ia,mv,'RECIPIENT_MANAGE',ma);
 perform set_config('grd.ia',ia::text,true); perform set_config('grd.ib',ib::text,true);
 perform set_config('grd.b',b::text,true); perform set_config('grd.sb',sb::text,true);
 perform set_config('grd.e',e::text,true); perform set_config('grd.se',se::text,true);
 perform set_config('grd.v',v::text,true); perform set_config('grd.sv',sv::text,true);
 perform set_config('grd.mv',mv::text,true);
end $$;
set local role authenticated;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; sa uuid:='00000000-0000-0000-0000-000000000002'; b uuid:=current_setting('grd.b')::uuid; e uuid:=current_setting('grd.e')::uuid; v uuid:=current_setting('grd.v')::uuid;
 ia uuid:=current_setting('grd.ia')::uuid; ib uuid:=current_setting('grd.ib')::uuid;
 s1 uuid; s2 uuid; sb uuid; g1 uuid; g2 uuid; gb uuid; r1 uuid; r2 uuid; rp uuid; rc uuid; rm uuid; n bigint;
 link jsonb; p jsonb; student_p jsonb:='{"student_code":"GRD-1","full_name":"Synthetic learner","phone":"0712345678","email":"student@example.invalid"}';
begin
 perform set_config('request.jwt.claim.sub',b::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','session_id',current_setting('grd.sb'),'is_anonymous',false)::text,true);
 sb:=(public.student_operation(ib,'CREATE_STUDENT',student_p)->>'id')::uuid;
 gb:=(public.guardian_operation(ib,'CREATE_GUARDIAN','{"full_name":"Synthetic foreign","phone":"0771234567"}')->>'id')::uuid;
 perform public.guardian_operation(ib,'LINK_GUARDIAN',jsonb_build_object('student_id',sb,'guardian_id',gb));
 perform set_config('request.jwt.claim.sub',a::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',sa,'is_anonymous',false)::text,true);
 s1:=(public.student_operation(ia,'CREATE_STUDENT',student_p)->>'id')::uuid;
 s2:=(public.student_operation(ia,'CREATE_STUDENT',student_p||'{"student_code":"GRD-2","full_name":"Synthetic sibling"}')->>'id')::uuid;
 g1:=(public.guardian_operation(ia,'CREATE_GUARDIAN','{"full_name":" Synthetic parent ","phone":"077 123-4567","email":" parent@example.invalid "}')->>'id')::uuid;
 if not exists(select 1 from public.guardians where id=g1 and full_name='Synthetic parent' and phone_e164='+94771234567' and email='parent@example.invalid') then raise exception 'Guardian normalization failed'; end if;
 begin perform public.guardian_operation(ia,'CREATE_GUARDIAN','{"full_name":"Bad","phone":"07712"}'); raise exception 'Bad phone allowed'; exception when invalid_parameter_value then null; end;
 g2:=(public.guardian_operation(ia,'CREATE_GUARDIAN','{"full_name":"Synthetic alternate","phone":"0771234567"}')->>'id')::uuid;
 link:=jsonb_build_object('student_id',s1,'guardian_id',g1,'relationship_label','Parent','is_primary',true);
 perform public.guardian_operation(ia,'LINK_GUARDIAN',link);
 perform public.guardian_operation(ia,'LINK_GUARDIAN',link||jsonb_build_object('student_id',s2));
 select count(id) into n from public.audit_events where institute_id=ia and action='LINK_GUARDIAN';
 perform public.guardian_operation(ia,'LINK_GUARDIAN',link);
 if n<>2 or (select count(id) from public.audit_events where institute_id=ia and action='LINK_GUARDIAN')<>n then raise exception 'Link replay failed'; end if;
 begin perform public.guardian_operation(ia,'LINK_GUARDIAN',link||jsonb_build_object('guardian_id',g2)); raise exception 'Second primary allowed'; exception when unique_violation then null; end;
 begin perform public.guardian_operation(ia,'LINK_GUARDIAN',link||jsonb_build_object('guardian_id',gb)); raise exception 'Foreign guardian allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.guardian_operation(ia,'LINK_GUARDIAN',link||jsonb_build_object('student_id',sb)); raise exception 'Foreign student allowed'; exception when invalid_parameter_value then null; end;
 if exists(select 1 from public.guardians where id=gb) or exists(select 1 from public.student_guardians where student_id=sb) then raise exception 'Tenant leak'; end if;
 p:=jsonb_build_object('student_id',s1,'guardian_id',g1,'purpose','ATTENDANCE','recipient_type','GUARDIAN','channel','SMS','permission_status','RECORDED','contact_verified',true);
 begin perform public.recipient_operation(ia,'UPSERT_NOTIFICATION_RECIPIENT',p||'{"contact_verified":false}'); raise exception 'Unverified contact accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.recipient_operation(ia,'UPSERT_NOTIFICATION_RECIPIENT',p||'{"permission_status":"NOT_REQUIRED"}'); raise exception 'Attendance without permission'; exception when invalid_parameter_value then null; end;
 begin perform public.recipient_operation(ia,'UPSERT_NOTIFICATION_RECIPIENT',p||'{"recipient_type":"STUDENT","guardian_id":null}'); raise exception 'Student attendance recipient'; exception when invalid_parameter_value then null; end;
 begin perform public.recipient_operation(ia,'UPSERT_NOTIFICATION_RECIPIENT',p||jsonb_build_object('guardian_id',g2)); raise exception 'Unlinked recipient'; exception when invalid_parameter_value then null; end;
 begin perform public.recipient_operation(ia,'UPSERT_NOTIFICATION_RECIPIENT',p||'{"destination":"+94799999999"}'); raise exception 'Destination override'; exception when invalid_parameter_value then null; end;
 r1:=(public.recipient_operation(ia,'UPSERT_NOTIFICATION_RECIPIENT',p)->>'id')::uuid;
 if not exists(select 1 from public.student_notification_recipients where id=r1 and active and destination='+94771234567' and permission_recorded_at is not null and contact_verified_at is not null and permission_recorded_by_membership_id=contact_verified_by_membership_id) then raise exception 'Evidence/destination failed'; end if;
 r2:=(public.recipient_operation(ia,'UPSERT_NOTIFICATION_RECIPIENT',p)->>'id')::uuid;
 if r1=r2 or not exists(select 1 from public.student_notification_recipients where id=r1 and not active and permission_status='RECORDED') then raise exception 'Recipient history lost'; end if;
 rp:=(public.recipient_operation(ia,'UPSERT_NOTIFICATION_RECIPIENT',p||'{"purpose":"PAYMENT","recipient_type":"STUDENT","guardian_id":null,"permission_status":"NOT_REQUIRED"}')->>'id')::uuid;
 rc:=(public.recipient_operation(ia,'UPSERT_NOTIFICATION_RECIPIENT',p||'{"purpose":"CARD","channel":"EMAIL"}')->>'id')::uuid;
 rm:=(public.recipient_operation(ia,'UPSERT_NOTIFICATION_RECIPIENT',p||'{"purpose":"CLASS_CHANGE"}')->>'id')::uuid;
 if (select count(*) from public.student_notification_recipients where student_id=s1 and active)<>4 then raise exception 'Purpose separation failed'; end if;
 begin perform public.guardian_operation(ia,'UPDATE_GUARDIAN',jsonb_build_object('guardian_id',g1,'full_name','Parent','phone','0770000000','email','parent@example.invalid')); raise exception 'Consent redirected'; exception when invalid_parameter_value then null; end;
 begin perform public.student_operation(ia,'UPDATE_STUDENT',student_p||jsonb_build_object('student_id',s1,'phone','0710000000')); raise exception 'Student consent redirected'; exception when invalid_parameter_value then null; end;
 begin perform public.guardian_operation(ia,'UNLINK_GUARDIAN',jsonb_build_object('student_id',s1,'guardian_id',g1)); raise exception 'Unlink with active recipient'; exception when invalid_parameter_value then null; end;
 begin perform public.student_operation(ia,'ARCHIVE_STUDENT',jsonb_build_object('student_id',s1)); raise exception 'Archive with active recipient'; exception when invalid_parameter_value then null; end;
 begin perform public.guardian_operation(ia,'ARCHIVE_GUARDIAN',jsonb_build_object('guardian_id',g1)); raise exception 'Archive linked guardian'; exception when invalid_parameter_value then null; end;
 begin update public.student_notification_recipients set active=false where id=r2; raise exception 'Direct write allowed'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',e::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',e,'role','authenticated','session_id',current_setting('grd.se'),'is_anonymous',false)::text,true);
 if not exists(select 1 from public.guardians where id=g1) or exists(select 1 from public.student_notification_recipients) then raise exception 'Enrolment staff read scope'; end if;
 begin perform public.recipient_operation(ia,'UPSERT_NOTIFICATION_RECIPIENT',p); raise exception 'Enrolment-only recipient write'; exception when insufficient_privilege then null; end;
 perform public.guardian_operation(ia,'LINK_GUARDIAN',link||jsonb_build_object('guardian_id',g2,'is_primary',false));
 perform set_config('request.jwt.claim.sub',v::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',v,'role','authenticated','session_id',current_setting('grd.sv'),'is_anonymous',false)::text,true);
 if not exists(select 1 from public.student_notification_recipients where id=r2) or exists(select 1 from public.students) then raise exception 'Recipient staff read scope'; end if;
 begin perform public.guardian_operation(ia,'CREATE_GUARDIAN','{"full_name":"Denied"}'); raise exception 'Recipient-only guardian write'; exception when insufficient_privilege then null; end;
 perform public.recipient_operation(ia,'REVOKE_NOTIFICATION_RECIPIENT',jsonb_build_object('recipient_id',r2));
 if not exists(select 1 from public.student_notification_recipients where id=r2 and not active and permission_status='REVOKED') then raise exception 'Revocation failed'; end if;
 perform set_config('request.jwt.claim.sub',a::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',sa,'is_anonymous',false)::text,true);
 perform public.recipient_operation(ia,'REVOKE_NOTIFICATION_RECIPIENT',jsonb_build_object('recipient_id',rp));
 perform public.recipient_operation(ia,'REVOKE_NOTIFICATION_RECIPIENT',jsonb_build_object('recipient_id',rc));
 perform public.recipient_operation(ia,'REVOKE_NOTIFICATION_RECIPIENT',jsonb_build_object('recipient_id',rm));
 select count(id) into n from public.audit_events where institute_id=ia and action='REVOKE_NOTIFICATION_RECIPIENT';
 perform public.recipient_operation(ia,'REVOKE_NOTIFICATION_RECIPIENT',jsonb_build_object('recipient_id',r2));
 if n<>4 or (select count(id) from public.audit_events where institute_id=ia and action='REVOKE_NOTIFICATION_RECIPIENT')<>n then raise exception 'Revocation replay audit'; end if;
 perform public.guardian_operation(ia,'UPDATE_GUARDIAN',jsonb_build_object('guardian_id',g1,'full_name','Parent','phone','0770000000'));
 perform public.student_operation(ia,'UPDATE_STUDENT',student_p||jsonb_build_object('student_id',s1,'phone','0710000000'));
 begin perform public.student_operation(ia,'ARCHIVE_STUDENT',jsonb_build_object('student_id',s1)); raise exception 'Archive linked student'; exception when invalid_parameter_value then null; end;
 perform public.guardian_operation(ia,'UNLINK_GUARDIAN',jsonb_build_object('student_id',s1,'guardian_id',g1));
 perform public.guardian_operation(ia,'UNLINK_GUARDIAN',jsonb_build_object('student_id',s1,'guardian_id',g2));
 perform public.guardian_operation(ia,'UNLINK_GUARDIAN',jsonb_build_object('student_id',s2,'guardian_id',g1));
 perform public.student_operation(ia,'ARCHIVE_STUDENT',jsonb_build_object('student_id',s1));
 perform public.guardian_operation(ia,'ARCHIVE_GUARDIAN',jsonb_build_object('guardian_id',g1));
 if not exists(select 1 from public.student_guardians where student_id=s1 and guardian_id=g1 and not active) or (select count(*) from public.student_notification_recipients where student_id=s1 and not active)<>5 then raise exception 'History missing'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.guardian_operation(ia,'CREATE_GUARDIAN','{"full_name":"Denied"}'); raise exception 'Missing session accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
delete from public.membership_permissions where membership_id=current_setting('grd.mv')::uuid and permission_code='RECIPIENT_MANAGE';
set local role authenticated;
do $$
begin
 perform set_config('request.jwt.claim.sub',current_setting('grd.v'),true); perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('grd.v'),'role','authenticated','session_id',current_setting('grd.sv'),'is_anonymous',false)::text,true);
 if exists(select 1 from public.student_notification_recipients) then raise exception 'Revoked staff reads'; end if;
 begin perform public.recipient_operation(current_setting('grd.ia')::uuid,'REVOKE_NOTIFICATION_RECIPIENT','{}'); raise exception 'Revoked staff writes'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$
declare t text;
begin
 foreach t in array array['guardians','student_guardians','student_notification_recipients'] loop
 if not (select relrowsecurity from pg_class where oid=('public.'||t)::regclass) or has_table_privilege('authenticated','public.'||t,'INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER') or has_table_privilege('anon','public.'||t,'SELECT') then raise exception 'Unexpected table grants %',t; end if;
 end loop;
 if has_function_privilege('anon','public.guardian_operation(uuid,text,jsonb)','EXECUTE') or has_function_privilege('anon','public.recipient_operation(uuid,text,jsonb)','EXECUTE') or has_function_privilege('authenticated','app_private.lock_people_actor(uuid,text)','EXECUTE') then raise exception 'Unexpected RPC grants'; end if;
 if exists(select 1 from public.audit_events where entity_type in ('guardians','student_guardians','student_notification_recipients') and (coalesce(before_data::text,'')||coalesce(after_data::text,'')) ~ 'example[.]invalid|94771234567|94712345678|Synthetic parent') then raise exception 'PII in audit'; end if;
end $$;
select 'PER-03.6 guardian recipient assertions completed' as test_result;
rollback;
do $$ begin if exists(select 1 from public.guardians) or exists(select 1 from public.student_guardians) or exists(select 1 from public.student_notification_recipients) then raise exception 'Guardian fixtures persisted'; end if; end $$;
select 'PER-03.6 rollback verified' as test_result;
