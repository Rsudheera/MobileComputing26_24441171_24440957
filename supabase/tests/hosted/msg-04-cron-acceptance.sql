-- MSG-04.7 hosted acceptance: isolated rollback-only synthetic cancellation.
-- Run as trusted postgres on development only; never enable real institutes.
-- Operator must select the approved development project, not production.
do $msg_accept$
declare
 u uuid:=gen_random_uuid(); i uuid:=gen_random_uuid(); m uuid:=gen_random_uuid();
 s uuid:=gen_random_uuid(); c uuid:=gen_random_uuid(); sess uuid:=gen_random_uuid();
 ch uuid:=gen_random_uuid(); did uuid; aid uuid; d date:=(clock_timestamp() at time zone 'Asia/Colombo')::date+1;
 st timestamptz; en timestamptz; email_value text:='msg-cron-'||u||'@example.invalid';
 cap jsonb; tick jsonb; env jsonb; cb jsonb; again jsonb; empty_tick jsonb;
begin
 if current_database()<>'postgres' or current_user<>'postgres' then raise exception 'Trusted development role required'; end if;
 if exists(select 1 from app_private.notification_simulation_schedules where enabled) then raise exception 'Existing enabled schedule: abort isolated acceptance'; end if;
 st:=(d+time '10:00') at time zone 'Asia/Colombo'; en:=st+interval '1 hour';
 begin
  insert into auth.users(id,email,email_confirmed_at) values(u,email_value,clock_timestamp());
  insert into public.institutes(id,institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
  values(i,'MSG-CI-'||i,'Synthetic MSG acceptance','Synthetic',email_value,'+94700000000','Synthetic',clock_timestamp(),clock_timestamp());
  insert into public.institute_memberships(id,institute_id,user_id,role,status,activated_at) values(m,i,u,'OWNER_ADMIN','ACTIVE',clock_timestamp());
  insert into public.students(id,institute_id,student_code,full_name,phone_e164) values(s,i,'MSG-SYNTHETIC','Synthetic Student','+94700000003');
  insert into public.classes(id,institute_id,class_code,name,subject) values(c,i,'MSG-SYNTHETIC','Synthetic Class','Math');
  insert into public.enrolments(institute_id,student_id,class_id,start_date,created_by_membership_id) values(i,s,c,d,m);
  insert into public.student_notification_recipients(institute_id,student_id,purpose,recipient_type,channel,destination,permission_status,contact_verified_at,contact_verified_by_membership_id)
  values(i,s,'CLASS_CHANGE','STUDENT','SMS','+94700000003','NOT_REQUIRED',clock_timestamp(),m);
  insert into public.sessions(id,institute_id,class_id,session_date,starts_at,ends_at,venue_name,status)
  values(sess,i,c,d,st,en,'Synthetic venue','CANCELLED');
  insert into public.session_change_history(id,institute_id,session_id,change_type,old_starts_at,old_ends_at,reason,changed_by_membership_id)
  values(ch,i,sess,'CANCEL',st,en,'Synthetic rollback-only acceptance',m);
  cap:=app_private.capture_notification_event(i,'SESSION_CANCELLED',ch);
  if cap->>'status' is distinct from 'CAPTURED' or cap->'summary'->>'queued_count' is distinct from '1' then raise exception 'Synthetic capture failed: %',cap->>'status'; end if;
  perform app_private.configure_notification_simulation_schedule(i,true,60);
  tick:=app_private.run_notification_simulation_scheduler_tick();
  did:=(tick->>'delivery_id')::uuid; aid:=(tick->>'attempt_id')::uuid;
  if tick->>'status' is distinct from 'SIMULATED' or tick->>'institute_id' is distinct from i::text or tick->'external_delivery_allowed' is distinct from 'false'::jsonb or did is null or aid is null then raise exception 'Synthetic scheduler failed: %/%',tick->>'status',tick->>'error_sqlstate'; end if;
  if not exists(select 1 from app_private.notification_delivery_state where institute_id=i and delivery_id=did and delivery_status='SENT' and attempt_count=1 and provider_reference like 'SIM-%') then raise exception 'Synthetic SENT state missing'; end if;
  if not exists(select 1 from app_private.notification_simulation_schedules where institute_id=i and run_count=1 and last_status='SIMULATED' and next_run_at>last_run_at) then raise exception 'Schedule telemetry missing'; end if;
  empty_tick:=app_private.run_notification_simulation_scheduler_tick();
  if empty_tick->>'status' is distinct from 'NO_DUE' then raise exception 'Schedule cadence failed'; end if;
  env:=app_private.build_simulated_notification_callback(i,aid,gen_random_uuid(),'DELIVERED');
  cb:=app_private.process_simulated_notification_callback(i,aid,env->>'provider_reference',(env->>'callback_event_id')::uuid,'DELIVERED',(env->>'event_epoch')::bigint,env->>'signature');
  again:=app_private.process_simulated_notification_callback(i,aid,env->>'provider_reference',(env->>'callback_event_id')::uuid,'DELIVERED',(env->>'event_epoch')::bigint,env->>'signature');
  if cb->>'disposition' is distinct from 'APPLIED' or cb->'external_delivery_allowed' is distinct from 'false'::jsonb or again is distinct from (cb||jsonb_build_object('status','EXISTING','created',false)) then raise exception 'Callback idempotency failed'; end if;
  if not exists(select 1 from app_private.notification_delivery_state where institute_id=i and delivery_id=did and delivery_status='DELIVERED' and attempt_count=1) then raise exception 'Synthetic DELIVERED state missing'; end if;
  perform app_private.configure_notification_simulation_schedule(i,false,60);
  if exists(select 1 from app_private.notification_simulation_schedules where institute_id=i and enabled) then raise exception 'Disable failed'; end if;
  raise sqlstate 'PZ001' using message='MSG acceptance succeeded; roll back fixture';
 exception when sqlstate 'PZ001' then null;
 end;
 if exists(select 1 from auth.users where id=u) or exists(select 1 from public.institutes where id=i)
 or exists(select 1 from app_private.notification_events where institute_id=i)
 or exists(select 1 from app_private.notification_simulation_schedules where institute_id=i)
 or exists(select 1 from app_private.notification_dispatch_attempts where institute_id=i)
 or exists(select 1 from app_private.notification_simulator_callbacks where institute_id=i) then raise exception 'Synthetic fixture leaked'; end if;
end
$msg_accept$;
select 'PASS: isolated synthetic capture, scheduler, SENT, signed DELIVERED, replay, disable and rollback' as result;
