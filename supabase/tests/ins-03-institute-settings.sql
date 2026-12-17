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

set local role authenticated;
do $$
declare ia uuid:=current_setting('msg.ia')::uuid; ib uuid:=current_setting('msg.ib')::uuid; s jsonb; p jsonb; b jsonb:='{"subtitle":"Synthetic <brand>","accent_color":"#123456","show_address":true,"show_logo":true}'; def jsonb:='{"subtitle":null,"accent_color":"#142d45","show_address":false,"show_logo":false}'; logo text:=repeat('112233',1024);
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 s:=public.get_institute_settings(ia);
 if s->>'revision'<>'0' or s->'receipt_branding' is distinct from def then raise exception 'Default settings incorrect'; end if;
 begin perform public.get_institute_settings(ib); raise exception 'Foreign read accepted'; exception when insufficient_privilege then null; end;
 begin perform public.set_institute_settings(ia,0,'Synthetic','Address',b,def,'bad'); raise exception 'Invalid logo accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.set_institute_settings(ia,0,'Synthetic','Address',b||'{"accent_color":"url(evil)"}',def,logo); raise exception 'Invalid branding accepted'; exception when invalid_parameter_value then null; end;
 p:=public.set_institute_settings(ia,0,'Synthetic MSG A','New address',b,def,logo);
 if p->>'status'<>'UPDATED' or p->'settings'->>'revision'<>'1' or p->'settings'->>'logo_rgb'<>logo then raise exception 'Update failed'; end if;
 p:=public.set_institute_settings(ia,0,'Synthetic MSG A','Other',b,def,logo);
 if p->>'status'<>'VERSION_CHANGED' then raise exception 'Stale update accepted'; end if;
 p:=public.set_institute_settings(ia,1,'Synthetic MSG A','New address',b,def,logo);
 if p->>'status'<>'NO_CHANGE' then raise exception 'No-op changed revision'; end if;
 p:=app_private.get_document_branding(ia,'RECEIPT');
 if p->>'display_address'<>'New address' or p->>'logo_rgb'<>logo then raise exception 'Receipt opt-in projection wrong'; end if;
 p:=app_private.get_document_branding(ia,'CARD');
 if p->>'display_address' is not null or p->>'logo_rgb' is not null then raise exception 'Card privacy wrong'; end if;
 perform public.set_notification_preferences(ia,0,true,false,'Test Sender');
 s:=public.get_institute_settings(ia);
 if s->'notification_preferences'->>'version'<>'1' or s->>'revision'<>'1' then raise exception 'Preference integration failed'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('msg.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('msg.staff'),'role','authenticated','session_id',current_setting('msg.staff_sid'),'is_anonymous',false)::text,true);
 begin perform public.get_institute_settings(ia); raise exception 'Staff profile access accepted'; exception when insufficient_privilege then null; end;
 begin perform public.set_institute_settings(ia,1,'Synthetic','Address',def,def,null); raise exception 'Staff write accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if (select count(*) from public.audit_events where action='SET_INSTITUTE_SETTINGS')<>1 or exists(select 1 from public.audit_events where action='SET_INSTITUTE_SETTINGS' and (after_data?'logo_rgb' or before_data?'logo_rgb')) then raise exception 'Audit incorrect'; end if;
 if (select notification_preferences->>'unrelated_setting' from public.institutes where id=current_setting('msg.ia')::uuid)<>'retain' then raise exception 'Unrelated preferences changed'; end if;
 if has_table_privilege('authenticated','app_private.institute_document_settings','SELECT') or has_function_privilege('anon','public.get_institute_settings(uuid)','EXECUTE') or has_function_privilege('anon','public.set_institute_settings(uuid,integer,text,text,jsonb,jsonb,text)','EXECUTE') then raise exception 'Grant leakage'; end if;
 update public.institutes set status='SUSPENDED' where id=current_setting('msg.ia')::uuid;
end $$;
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 begin perform public.get_institute_settings(current_setting('msg.ia')::uuid); raise exception 'Suspended tenant accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
select 'INS-03 settings assertions completed' as test_result;
rollback;
