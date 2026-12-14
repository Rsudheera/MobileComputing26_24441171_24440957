-- MSG-01.2 rollback-only safe renderer and synthetic preview regression.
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
declare e jsonb; vals jsonb; p jsonb; d text;
begin
 e:=app_private.estimate_sms_segments(repeat('A',160));
 if e->>'encoding_estimate'<>'GSM_7' or e->>'encoding_units'<>'160' or e->>'estimated_segments'<>'1' then raise exception 'Single GSM boundary mismatch'; end if;
 e:=app_private.estimate_sms_segments(repeat('A',161));
 if e->>'estimated_segments'<>'2' or e->>'segment_capacity_units'<>'153' then raise exception 'Multipart GSM boundary mismatch'; end if;
 e:=app_private.estimate_sms_segments(repeat('A',152)||'^'||repeat('B',152));
 if e->>'encoding_units'<>'306' or e->>'estimated_segments'<>'3' then raise exception 'GSM extension split mismatch'; end if;
 e:=app_private.estimate_sms_segments('£€é^');
 if e->>'encoding_units'<>'6' or e->>'encoding_estimate'<>'GSM_7' then raise exception 'GSM alphabet mismatch'; end if;
 e:=app_private.estimate_sms_segments(repeat('中',70));
 if e->>'encoding_estimate'<>'UNICODE_UTF16' or e->>'encoding_units'<>'70' or e->>'estimated_segments'<>'1' then raise exception 'Unicode boundary mismatch'; end if;
 e:=app_private.estimate_sms_segments(repeat('中',71));
 if e->>'estimated_segments'<>'2' or e->>'segment_capacity_units'<>'67' then raise exception 'Multipart Unicode mismatch'; end if;
 e:=app_private.estimate_sms_segments(repeat('中',66)||'😀'||repeat('中',66));
 if e->>'encoding_units'<>'134' or e->>'character_count'<>'133' or e->>'estimated_segments'<>'3' then raise exception 'UTF16 surrogate boundary mismatch'; end if;
 e:=app_private.estimate_sms_segments('a'||chr(96));
 if e->>'encoding_estimate'<>'UNICODE_UTF16' then raise exception 'Non-GSM ASCII mismatch'; end if;
 vals:=jsonb_build_object('institute_name','Example Institute','receipt_number','RCPT-00000000000000000000000000000001','amount_lkr','4000.00','class_period_summary','Mathematics (Dec 2026); Science (Dec 2026)','payment_date','14 Dec 2026');
 p:=app_private.render_notification_template('PAYMENT_CONFIRMED',1,vals);
 if p->>'body' is distinct from 'Example Institute: Payment received. Receipt RCPT-00000000000000000000000000000001; LKR 4000.00; Mathematics (Dec 2026); Science (Dec 2026); payment date 14 Dec 2026.'
 or p->>'template_version'<>'1' or p->'sms'->'provider_verified' is distinct from 'false'::jsonb then raise exception 'Exact payment rendering mismatch'; end if;
 begin perform app_private.render_notification_template('PAYMENT_CONFIRMED',1,vals-'payment_date'); raise exception 'Missing field accepted'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'INVALID_NOTIFICATION_VALUES' then raise; end if; end;
 begin perform app_private.render_notification_template('PAYMENT_CONFIRMED',1,vals||jsonb_build_object('phone','+94700000000')); raise exception 'Extra field accepted'; exception when invalid_parameter_value then null; end;
 begin perform app_private.render_notification_template('PAYMENT_CONFIRMED',1,vals||jsonb_build_object('amount_lkr',4000)); raise exception 'Non-string amount accepted'; exception when invalid_parameter_value then null; end;
 begin perform app_private.render_notification_template('PAYMENT_CONFIRMED',1,vals||jsonb_build_object('amount_lkr','0.00')); raise exception 'Zero amount accepted'; exception when invalid_parameter_value then null; end;
 begin perform app_private.render_notification_template('PAYMENT_CONFIRMED',1,vals||jsonb_build_object('receipt_number','invalid')); raise exception 'Invalid receipt accepted'; exception when invalid_parameter_value then null; end;
 begin perform app_private.render_notification_template('PAYMENT_CONFIRMED',1,vals||jsonb_build_object('institute_name','{{payment_date}}')); raise exception 'Nested placeholder accepted'; exception when invalid_parameter_value then null; end;
 begin perform app_private.render_notification_template('PAYMENT_CONFIRMED',1,vals||jsonb_build_object('institute_name','Example'||chr(10)||'Injected')); raise exception 'Control character accepted'; exception when invalid_parameter_value then null; end;
 begin perform app_private.render_notification_template('PAYMENT_CONFIRMED',1,vals||jsonb_build_object('class_period_summary',repeat('x',3001))); raise exception 'Overlong summary accepted'; exception when invalid_parameter_value then null; end;
 begin perform app_private.render_notification_template('PAYMENT_CONFIRMED',99,vals); raise exception 'Unknown version accepted'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'NOTIFICATION_TEMPLATE_NOT_FOUND' then raise; end if; end;
 -- Catalog versions remain append-only, explicit lookup never silently selects latest.
 insert into app_private.notification_templates(event_type,version,body,required_fields)
 values('PAYMENT_CONFIRMED',2,'{{institute_name}}: Received LKR {{amount_lkr}}; receipt {{receipt_number}}; {{class_period_summary}}; {{payment_date}}.',array['institute_name','receipt_number','amount_lkr','class_period_summary','payment_date']);
 if app_private.render_notification_template('PAYMENT_CONFIRMED',1,vals) is distinct from p
 or app_private.render_notification_template('PAYMENT_CONFIRMED',null,vals)->>'template_version'<>'2' then raise exception 'Template version selection mismatch'; end if;
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('msg.ia')::uuid; ib uuid:=current_setting('msg.ib')::uuid; event text; p jsonb; d text;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 foreach event in array array['PAYMENT_CONFIRMED','SESSION_CANCELLED','SESSION_RESCHEDULED','ATTENDANCE_PRESENT','ATTENDANCE_ABSENT'] loop
 p:=public.preview_notification_template(ia,event,1);
 if p->>'status'<>'PREVIEW' or p->>'event_type'<>event or p->>'template_version'<>'1' or p->>'institute_id'<>ia::text
 or p->'synthetic' is distinct from 'true'::jsonb or p->'queued' is distinct from 'false'::jsonb or p->'binding' is distinct from 'false'::jsonb
 or p->'provider_ready' is distinct from 'false'::jsonb or p->>'delivery_activation'<>'NOT_CONFIGURED'
 or p->>'preference_version'<>'0' or p->>'body' ~ '[{}]' or p->>'body' not like 'Example Institute:%'
 or p->'notification_enabled' is distinct from to_jsonb(event not in ('ATTENDANCE_PRESENT','ATTENDANCE_ABSENT'))
 then raise exception 'Synthetic preview mismatch: %',event; end if;
 end loop;
 p:=public.preview_notification_template(ia,'PAYMENT_CONFIRMED');
 if p->>'template_version'<>'2' then raise exception 'Latest preview version mismatch'; end if;
 p:=public.preview_notification_template(ia,'ATTENDANCE_PRESENT');
 if p->>'body' not like '%checked in%' then raise exception 'Check-in wording mismatch'; end if;
 p:=public.preview_notification_template(ia,'ATTENDANCE_ABSENT');
 if p->>'body' not like '%after session finalization%' then raise exception 'Absence wording mismatch'; end if;
 begin perform public.preview_notification_template(ia,'BIRTHDAY'); raise exception 'Birthday preview allowed'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'INVALID_NOTIFICATION_TEMPLATE' then raise; end if; end;
 begin perform public.preview_notification_template(ib,'PAYMENT_CONFIRMED'); raise exception 'Cross tenant preview allowed'; exception when insufficient_privilege then null; end;
 begin perform app_private.render_notification_template('PAYMENT_CONFIRMED',1,'{}'); raise exception 'Direct renderer allowed'; exception when insufficient_privilege then null; end;
 begin perform app_private.estimate_sms_segments('text'); raise exception 'Direct segment helper allowed'; exception when insufficient_privilege then null; end;
 p:=public.set_notification_preferences(ia,0,true,false,null);
 if p->>'status'<>'UPDATED' then raise exception 'Fixture settings write failed'; end if;
 p:=public.preview_notification_template(ia,'ATTENDANCE_PRESENT');
 if p->'notification_enabled' is distinct from 'true'::jsonb or p->>'preference_version'<>'1' or p->'queued' is distinct from 'false'::jsonb then raise exception 'Enabled preference preview mismatch'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('msg.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('msg.staff'),'role','authenticated','session_id',current_setting('msg.staff_sid'),'is_anonymous',false)::text,true);
 p:=public.preview_notification_template(ia,'SESSION_CANCELLED');
 if p->>'status'<>'PREVIEW' then raise exception 'Delegated preview denied'; end if;
end $$;
reset role;
delete from public.membership_permissions where membership_id=current_setting('msg.ms')::uuid and permission_code='NOTIFICATION_MANAGE';
set local role authenticated;
do $$ begin
 begin perform public.preview_notification_template(current_setting('msg.ia')::uuid,'SESSION_CANCELLED'); raise exception 'Revoked permission preview allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if (select count(*) from public.audit_events)<>1 or (select count(*) from public.audit_events where action='SET_NOTIFICATION_PREFERENCES')<>1
 or exists(select 1 from public.payment_transactions) or exists(select 1 from app_private.attendance_records) or exists(select 1 from public.student_notification_recipients) then raise exception 'Preview created business writes'; end if;
 if has_function_privilege('anon','public.preview_notification_template(uuid,text,integer)','EXECUTE')
 or not has_function_privilege('authenticated','public.preview_notification_template(uuid,text,integer)','EXECUTE')
 or has_function_privilege('authenticated','app_private.render_notification_template(text,integer,jsonb)','EXECUTE')
 or has_function_privilege('authenticated','app_private.estimate_sms_segments(text)','EXECUTE') then raise exception 'Renderer grants incorrect'; end if;
end $$;
select 'MSG-01.2 template rendering assertions completed' as test_result;
rollback;
