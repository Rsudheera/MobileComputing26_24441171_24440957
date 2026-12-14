-- MSG-01.1 rollback-only notification settings and catalog regression.
begin;
do $$
declare ia uuid; ib uuid; ma uuid; mb uuid; staff_id uuid:=gen_random_uuid(); staff_sid uuid:=gen_random_uuid(); ms uuid; other_id uuid:=gen_random_uuid(); other_sid uuid:=gen_random_uuid(); mo uuid;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 insert into auth.users(id,email,email_confirmed_at) values(staff_id,'msg-staff@example.invalid',now()),(other_id,'msg-owner-b@example.invalid',now());
 insert into auth.sessions(id,user_id) values(staff_sid,staff_id),(other_sid,other_id);
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at,notification_preferences)
 values('MSG-A','Synthetic MSG A','Synthetic','msg-a@example.invalid','+94700000000','Synthetic',now(),now(),'{"unrelated_setting":"retain"}') returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('MSG-B','Synthetic MSG B','Synthetic','msg-b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at)
 values(ia,'00000000-0000-0000-0000-000000000001','OWNER_ADMIN','ACTIVE',now()) returning id into ma;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at)
 values(ib,other_id,'OWNER_ADMIN','ACTIVE',now()) returning id into mo;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at)
 values(ia,staff_id,'ADMIN_STAFF','ACTIVE',now()) returning id into ms;
 insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,ms,'NOTIFICATION_MANAGE',ma);
 perform set_config('msg.ia',ia::text,true); perform set_config('msg.ib',ib::text,true);
 perform set_config('msg.ma',ma::text,true); perform set_config('msg.ms',ms::text,true);
 perform set_config('msg.staff',staff_id::text,true); perform set_config('msg.staff_sid',staff_sid::text,true);
 perform set_config('msg.other',other_id::text,true); perform set_config('msg.other_sid',other_sid::text,true);
end $$;
do $$
declare d text;
begin
 if (select count(*) from app_private.notification_templates)<>5
 or exists(select 1 from app_private.notification_templates where version<>1 or channel<>'SMS' or language_code<>'en') then raise exception 'Seed catalog mismatch'; end if;
 if not exists(select 1 from app_private.notification_templates where event_type='PAYMENT_CONFIRMED' and required_fields=array['institute_name','receipt_number','amount_lkr','class_period_summary','payment_date']) then raise exception 'Receipt template fields missing'; end if;
 if not exists(select 1 from app_private.notification_templates where event_type='ATTENDANCE_PRESENT' and body like '%checked in%' and body not like '%completed%') then raise exception 'Check-in wording mismatch'; end if;
 begin
 insert into app_private.notification_templates(event_type,version,body,required_fields) values('SESSION_CANCELLED',2,'{{institute_name}} {{class_name}} {{unknown}}',array['institute_name','class_name','old_schedule']);
 raise exception 'Invalid placeholder accepted';
 exception when check_violation then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'INVALID_NOTIFICATION_TEMPLATE' then raise; end if; end;
 begin
 insert into app_private.notification_templates(event_type,version,body,required_fields) values('SESSION_CANCELLED',2,'{{institute_name}} {{class_name}} {{old_schedule}} {oops}',array['institute_name','class_name','old_schedule']);
 raise exception 'Malformed placeholder accepted';
 exception when check_violation then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'INVALID_NOTIFICATION_TEMPLATE' then raise; end if; end;
 begin update app_private.notification_templates set body='Rewrite'; raise exception 'Template mutable'; exception when object_not_in_prerequisite_state then null; end;
 begin delete from app_private.notification_templates; raise exception 'Template deletable'; exception when object_not_in_prerequisite_state then null; end;
 begin truncate app_private.notification_templates; raise exception 'Template truncatable'; exception when object_not_in_prerequisite_state then null; end;
 begin update public.institutes set notification_preferences='{"sms_v1":{"version":1,"attendance_present_enabled":"true","attendance_absent_enabled":false,"requested_sms_sender":null}}' where id=current_setting('msg.ia')::uuid;
 raise exception 'Invalid settings shape accepted'; exception when check_violation then null; end;
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('msg.ia')::uuid; ib uuid:=current_setting('msg.ib')::uuid; cfg jsonb; p jsonb; d text;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 cfg:=public.get_notification_configuration(ia);
 if cfg->'preferences' is distinct from '{"version":0,"attendance_present_enabled":false,"attendance_absent_enabled":false,"requested_sms_sender":null,"payment_sms_enabled":true,"class_change_sms_enabled":true,"delivery_activation":"NOT_CONFIGURED","language_code":"en"}'::jsonb
 or cfg->'can_edit_preferences' is distinct from 'true'::jsonb or cfg->'provider_ready' is distinct from 'false'::jsonb
 or jsonb_array_length(cfg->'templates')<>5 then raise exception 'Default config mismatch'; end if;
 begin perform public.get_notification_configuration(ib); raise exception 'Cross tenant read allowed'; exception when insufficient_privilege then null; end;
 begin perform public.set_notification_preferences(ib,0,true,true,'Test Sender'); raise exception 'Cross tenant write allowed'; exception when insufficient_privilege then null; end;
 begin perform 1 from app_private.notification_templates; raise exception 'Direct catalog read allowed'; exception when insufficient_privilege then null; end;
 begin perform notification_preferences from public.institutes where id=ia; raise exception 'Direct preference read allowed'; exception when insufficient_privilege then null; end;
 begin update public.institutes set notification_preferences='{}' where id=ia; raise exception 'Direct preference write allowed'; exception when insufficient_privilege then null; end;
 begin perform public.set_notification_preferences(ia,0,true,false,'Bad!'); raise exception 'Invalid sender accepted'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'INVALID_NOTIFICATION_PREFERENCES' then raise; end if; end;
 begin perform public.set_notification_preferences(ia,0,null,false,null); raise exception 'Null preference accepted'; exception when invalid_parameter_value then null; end;
 p:=public.set_notification_preferences(ia,0,false,false,null);
 if p->>'status'<>'NO_CHANGE' or p->'created' is distinct from 'false'::jsonb then raise exception 'Default no-op failed'; end if;
 p:=public.set_notification_preferences(ia,0,true,false,'  Test Sender  ');
 if p->>'status'<>'UPDATED' or p->'created' is distinct from 'true'::jsonb or p->'preferences'->>'version'<>'1'
 or p->'preferences'->>'requested_sms_sender'<>'Test Sender' or p->'preferences'->'attendance_present_enabled' is distinct from 'true'::jsonb
 or p->'preferences'->'attendance_absent_enabled' is distinct from 'false'::jsonb or p->'preferences'->>'delivery_activation'<>'NOT_CONFIGURED' then raise exception 'First settings write mismatch'; end if;
 p:=public.set_notification_preferences(ia,0,false,true,null);
 if p->>'status'<>'VERSION_CHANGED' or p->'preferences'->>'version'<>'1' then raise exception 'Stale settings accepted'; end if;
 p:=public.set_notification_preferences(ia,1,true,false,'Test Sender');
 if p->>'status'<>'NO_CHANGE' or p->'preferences'->>'version'<>'1' then raise exception 'Unchanged settings created version'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('msg.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('msg.staff'),'role','authenticated','session_id',current_setting('msg.staff_sid'),'is_anonymous',false)::text,true);
 cfg:=public.get_notification_configuration(ia);
 if cfg->'can_edit_preferences' is distinct from 'false'::jsonb or cfg->'preferences'->>'version'<>'1' then raise exception 'Delegated config read mismatch'; end if;
 begin perform public.set_notification_preferences(ia,1,false,true,null); raise exception 'Staff changed institute settings'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('msg.other'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('msg.other'),'role','authenticated','session_id',current_setting('msg.other_sid'),'is_anonymous',false)::text,true);
 cfg:=public.get_notification_configuration(ib);
 if cfg->'preferences'->>'version'<>'0' then raise exception 'Tenant B inherited A settings'; end if;
 begin perform public.get_notification_configuration(ia); raise exception 'Foreign owner read allowed'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
end $$;
reset role;
alter table public.audit_events add constraint msg_force_audit_failure check(action<>'SET_NOTIFICATION_PREFERENCES') not valid;
set local role authenticated;
do $$ declare d text; begin
 begin perform public.set_notification_preferences(current_setting('msg.ia')::uuid,1,false,true,null);
 raise exception 'Forced audit failure accepted'; exception when check_violation then get stacked diagnostics d=constraint_name; if d is distinct from 'msg_force_audit_failure' then raise; end if; end;
end $$;
reset role;
alter table public.audit_events drop constraint msg_force_audit_failure;
do $$ begin
 if (select notification_preferences->'sms_v1'->>'version' from public.institutes where id=current_setting('msg.ia')::uuid)<>'1'
 or (select count(*) from public.audit_events)<>1 then raise exception 'Audit rollback leaked settings'; end if;
end $$;
set local role authenticated;
do $$ declare p jsonb; begin
 p:=public.set_notification_preferences(current_setting('msg.ia')::uuid,1,false,true,null);
 if p->>'status'<>'UPDATED' or p->'preferences'->>'version'<>'2' or p->'preferences'->'attendance_present_enabled' is distinct from 'false'::jsonb
 or p->'preferences'->'attendance_absent_enabled' is distinct from 'true'::jsonb or p->'preferences'->'requested_sms_sender' is distinct from 'null'::jsonb
 or p->'preferences'->>'delivery_activation'<>'NOT_CONFIGURED' then raise exception 'Second settings write mismatch'; end if;
end $$;
reset role;
delete from public.membership_permissions where membership_id=current_setting('msg.ms')::uuid and permission_code='NOTIFICATION_MANAGE';
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub',current_setting('msg.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('msg.staff'),'role','authenticated','session_id',current_setting('msg.staff_sid'),'is_anonymous',false)::text,true);
 begin perform public.get_notification_configuration(current_setting('msg.ia')::uuid); raise exception 'Revoked permission still usable'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$
declare ia uuid:=current_setting('msg.ia')::uuid; ib uuid:=current_setting('msg.ib')::uuid;
begin
 if (select notification_preferences->>'unrelated_setting' from public.institutes where id=ia) is distinct from 'retain'
 or (select notification_preferences from public.institutes where id=ib) is distinct from '{}'::jsonb
 or (select count(*) from public.audit_events)<>2
 or (select count(*) from public.audit_events where institute_id=ia and entity_id=ia and actor_membership_id=current_setting('msg.ma')::uuid and action='SET_NOTIFICATION_PREFERENCES' and before_data->>'version'='0' and after_data->>'version'='1')<>1
 or (select count(*) from public.audit_events where institute_id=ia and entity_id=ia and action='SET_NOTIFICATION_PREFERENCES' and before_data->>'version'='1' and after_data=app_private.resolve_notification_preferences(ia))<>1 then raise exception 'Settings audit or tenant isolation mismatch'; end if;
 if has_table_privilege('authenticated','app_private.notification_templates','SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
 or has_table_privilege('anon','app_private.notification_templates','SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
 or has_function_privilege('anon','public.get_notification_configuration(uuid)','EXECUTE')
 or has_function_privilege('anon','public.set_notification_preferences(uuid,integer,boolean,boolean,text)','EXECUTE')
 or not has_function_privilege('authenticated','public.get_notification_configuration(uuid)','EXECUTE')
 or not has_function_privilege('authenticated','public.set_notification_preferences(uuid,integer,boolean,boolean,text)','EXECUTE')
 or not (select relrowsecurity from pg_class where oid='app_private.notification_templates'::regclass)
 then raise exception 'Notification configuration grants incorrect'; end if;
 if exists(select 1 from public.payment_transactions) or exists(select 1 from app_private.attendance_records) or exists(select 1 from public.student_notification_recipients) then raise exception 'Unrelated business writes'; end if;
end $$;
select 'MSG-01.1 notification foundation assertions completed' as test_result;
rollback;
