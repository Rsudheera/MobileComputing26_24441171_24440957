-- MSG-05.2 regression in a disposable CI clone only. ON_ERROR_STOP required.
-- Setup commits in the clone; the next DO starts a new transaction. The CI
-- workflow drops the entire clone, including immutable fixture evidence.
-- Never execute against hosted or shared data. No provider invocation.
do $sch$
declare u uuid:=gen_random_uuid(); us uuid:=gen_random_uuid(); i uuid:=gen_random_uuid(); ib uuid:=gen_random_uuid();
 m uuid:=gen_random_uuid(); c uuid:=gen_random_uuid(); c2 uuid:=gen_random_uuid(); s1 uuid:=gen_random_uuid(); s2 uuid:=gen_random_uuid(); s3 uuid:=gen_random_uuid();
 d date:=(clock_timestamp() at time zone 'Asia/Colombo')::date+3; sid uuid; original uuid; replacement uuid; newest uuid; ch uuid; h2 uuid; h3 uuid; did uuid; p jsonb; q jsonb; r jsonb; v jsonb;
 baseline bigint; aid uuid; did2 uuid; old_did uuid; payload jsonb; oldclaims text:=current_setting('request.jwt.claims',true); oldsub text:=current_setting('request.jwt.claim.sub',true);
begin
 if current_database()<>'msg05_ci' or current_user<>'postgres' then raise exception 'Disposable msg05_ci clone only'; end if;
 if exists(select 1 from app_private.notification_simulation_schedules where enabled) then raise exception 'Enabled schedule: abort acceptance'; end if;
 insert into auth.users(id,email,email_confirmed_at) values(u,'sch-msg-'||u||'@example.invalid',clock_timestamp());
 insert into auth.sessions(id,user_id) values(us,u);
 insert into public.institutes(id,institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values(i,'SCH-MSG-'||i,'Synthetic SCH','Synthetic','sch-a@example.invalid','+94700000000','Synthetic',now(),now()),
 (ib,'SCH-MSG-'||ib,'Synthetic foreign','Synthetic','sch-b@example.invalid','+94700000000','Synthetic',now(),now());
 insert into public.institute_memberships(id,institute_id,user_id,role,status,activated_at) values(m,i,u,'OWNER_ADMIN','ACTIVE',now());
 insert into public.classes(id,institute_id,class_code,name,subject) values(c,i,'SCH-A','Synthetic Math','Math'),(c2,ib,'SCH-B','Synthetic foreign','Math');
 insert into public.students(id,institute_id,student_code,full_name,phone_e164) values(s1,i,'SCH-1','Synthetic One','+94700000001'),(s2,i,'SCH-2','Synthetic Two',null),(s3,i,'SCH-3','Synthetic Future','+94700000003');
 insert into public.enrolments(institute_id,student_id,class_id,start_date,created_by_membership_id) values(i,s1,c,d,m),(i,s2,c,d,m),(i,s3,c,d+10,m);
 insert into public.student_notification_recipients(institute_id,student_id,purpose,recipient_type,channel,destination,permission_status,contact_verified_at,contact_verified_by_membership_id)
 values(i,s1,'CLASS_CHANGE','STUDENT','SMS','+94700000001','NOT_REQUIRED',clock_timestamp(),m);
 perform set_config('request.jwt.claim.sub',u::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','session_id',us,'is_anonymous',false)::text,true);
 -- Create a historical queued notification before explicit activation.
 p:=public.class_operation(i,'CREATE_SESSION',jsonb_build_object('class_id',c,'starts_at',d::text||'T10:00:00+05:30','ends_at',d::text||'T11:00:00+05:30','venue_name','Synthetic Hall'));
 sid:=(p->>'id')::uuid;
 perform public.class_operation(i,'CANCEL_SESSION',jsonb_build_object('class_id',c,'session_id',sid,'reason','Historical cancellation'));
 select id into strict old_did from app_private.notification_deliveries where institute_id=i and student_id=s1 and initial_status='QUEUED';
 if app_private.claim_notify_lk_test_delivery(i,old_did)->>'status' is distinct from 'NOT_AUTHORIZED' then raise exception 'Default live enablement'; end if;
 perform app_private.configure_notification_simulation_schedule(i,true,60);
 begin perform app_private.configure_notify_lk_test(i,'+94700000001',2); raise exception 'Concurrent simulation enabled'; exception when object_not_in_prerequisite_state then null; end;
 perform app_private.configure_notification_simulation_schedule(i,false,60);
 p:=app_private.configure_notify_lk_test(i,'+94700000001',2);
 if p->>'status' is distinct from 'CONFIGURED' or p?'destination' then raise exception 'Config mismatch or leak'; end if;
 begin perform app_private.configure_notification_simulation_schedule(i,true,60); raise exception 'Simulation re-enabled'; exception when object_not_in_prerequisite_state then null; end;
 begin perform app_private.configure_notify_lk_test(i,'+94700000003',20); raise exception 'Config overwritten'; exception when object_not_in_prerequisite_state then null; end;
 if app_private.claim_notify_lk_test_delivery(i,old_did)->>'status' is distinct from 'NOT_AUTHORIZED' then raise exception 'Historical delivery authorized'; end if;
 -- A direct simulator attempt must fail, even without a schedule.
 begin perform app_private.run_notification_simulation_step(i,'ACCEPTED'); raise exception 'Simulation started'; exception when object_not_in_prerequisite_state then null; end;
 -- A new source created in the SAME transaction still has occurred_at=now(),
 -- before configuration. Verify conservative rejection without weakening the cutoff.
 p:=public.class_operation(i,'CREATE_SESSION',jsonb_build_object('class_id',c,'starts_at',(d+5)::text||'T10:00:00+05:30','ends_at',(d+5)::text||'T11:00:00+05:30','venue_name','Synthetic Hall'));
 sid:=(p->>'id')::uuid;
 perform public.class_operation(i,'CANCEL_SESSION',jsonb_build_object('class_id',c,'session_id',sid,'reason','Same transaction cancellation'));
 select x.id into strict did from app_private.notification_deliveries x join app_private.notification_events e on e.id=x.event_id
 join public.session_change_history h on h.id=e.source_id where x.institute_id=i and x.student_id=s1 and h.session_id=sid and x.initial_status='QUEUED';
 if not exists(select 1 from app_private.notification_deliveries x join app_private.notification_events e on e.id=x.event_id
 join app_private.notification_live_test_config cfg on cfg.institute_id=x.institute_id
 where x.id=did and e.occurred_at<cfg.enabled_at and x.captured_at>=cfg.enabled_at) then raise exception 'Same transaction timestamp fixture mismatch'; end if;
 if app_private.claim_notify_lk_test_delivery(i,did)->>'status' is distinct from 'NOT_AUTHORIZED' then raise exception 'Pre-activation source authorized'; end if;
 -- Only synthetic IDs are retained in the psql session across transactions.
 perform set_config('msg05.fixture',jsonb_build_object('u',u,'us',us,'i',i,'ib',ib,'c',c,'s1',s1,'d',d,'old_did',old_did,'same_tx_did',did)::text,false);
end
$sch$;
-- The first DO committed. No explicit BEGIN around both DO statements.
do $live$
declare f jsonb:=current_setting('msg05.fixture')::jsonb;
 u uuid:=(f->>'u')::uuid; us uuid:=(f->>'us')::uuid; i uuid:=(f->>'i')::uuid; ib uuid:=(f->>'ib')::uuid;
 c uuid:=(f->>'c')::uuid; s1 uuid:=(f->>'s1')::uuid; d date:=(f->>'d')::date;
 old_did uuid:=(f->>'old_did')::uuid; same_tx_did uuid:=(f->>'same_tx_did')::uuid;
 sid uuid; did uuid; did2 uuid; aid uuid; p jsonb; q jsonb; payload jsonb; baseline integer;
begin
 if current_database()<>'msg05_ci' or current_user<>'postgres' then raise exception 'Disposable msg05_ci clone only'; end if;
 if not exists(select 1 from app_private.notification_live_test_config cfg where cfg.institute_id=i and cfg.disabled_at is null and cfg.enabled_at<now()) then raise exception 'Fixture needs committed activation before producer transaction'; end if;
 begin
 perform set_config('request.jwt.claim.sub',u::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','session_id',us,'is_anonymous',false)::text,true);
 if app_private.claim_notify_lk_test_delivery(i,old_did)->>'status' is distinct from 'NOT_AUTHORIZED'
 or app_private.claim_notify_lk_test_delivery(i,same_tx_did)->>'status' is distinct from 'NOT_AUTHORIZED' then raise exception 'Committed historical source was authorized'; end if;
 -- Two fresh real cancellation events after a committed activation, for the approved number.
 for baseline in 1..2 loop
 p:=public.class_operation(i,'CREATE_SESSION',jsonb_build_object('class_id',c,'starts_at',(d+baseline::integer)::text||'T10:00:00+05:30','ends_at',(d+baseline::integer)::text||'T11:00:00+05:30','venue_name','Synthetic Hall'));
 sid:=(p->>'id')::uuid;
 perform public.class_operation(i,'CANCEL_SESSION',jsonb_build_object('class_id',c,'session_id',sid,'reason','Synthetic live cancellation'));
 select x.id into strict did from app_private.notification_deliveries x join app_private.notification_events e on e.id=x.event_id
 join public.session_change_history h on h.id=e.source_id where x.institute_id=i and x.student_id=s1 and h.session_id=sid and x.initial_status='QUEUED';
 if app_private.claim_notify_lk_test_delivery(ib,did)->>'status' is distinct from 'NOT_AUTHORIZED' then raise exception 'Foreign delivery authorized'; end if;
 if not exists(select 1 from app_private.notification_deliveries x join app_private.notification_events e on e.id=x.event_id
 join app_private.notification_live_test_config cfg on cfg.institute_id=x.institute_id
 where x.id=did and e.occurred_at>=cfg.enabled_at and x.captured_at>=cfg.enabled_at) then raise exception 'Fresh event timestamp fixture mismatch'; end if;
 if app_private.notification_reservation_failure(i,did) is not null then raise exception 'Fresh source or recipient failed revalidation'; end if;
 if not app_private.notify_lk_test_eligible(i,did) then raise exception 'Fresh delivery failed live eligibility'; end if;
 if baseline=1 then
  -- A rollback never leaves an attempt. A new transaction/claim is required.
  begin p:=app_private.claim_notify_lk_test_delivery(i,did); if p->>'status' is distinct from 'STARTED' then raise exception 'Rollback claim failed: status %',p->>'status'; end if; raise sqlstate 'PZ002'; exception when sqlstate 'PZ002' then null; end;
  if exists(select 1 from app_private.notification_dispatch_attempts where delivery_id=did) then raise exception 'Rollback left attempt'; end if;
 end if;
 payload:=app_private.claim_notify_lk_test_delivery(i,did);
 if payload->>'status' is distinct from 'STARTED' or payload->'may_send' is distinct from 'true'::jsonb or payload->>'destination' is distinct from '+94700000001' or payload->>'sender_id' is distinct from 'NotifyDEMO'
 or payload->>'message_body' is distinct from (select message_body from app_private.notification_deliveries where id=did) then raise exception 'Live payload mismatch: status %',payload->>'status'; end if;
 aid:=(payload->>'attempt_id')::uuid;
 q:=app_private.claim_notify_lk_test_delivery(i,did);
 if q->'may_send' is distinct from 'false'::jsonb or q?'destination' or q?'message_body' then raise exception 'Replay exposed payload'; end if;
 begin perform app_private.record_notification_simulation_outcome(i,aid,'ACCEPTED'); raise exception 'Fabricated simulation accepted'; exception when check_violation then null; end;
 if app_private.record_notify_lk_test_outcome(ib,aid,'ACCEPTED')->>'status' is distinct from 'ATTEMPT_NOT_FOUND' then raise exception 'Foreign outcome accepted'; end if;
 if baseline=1 then
  p:=app_private.record_notify_lk_test_outcome(i,aid,'ACCEPTED');
  if p->'created' is distinct from 'true'::jsonb or p->'provider_reference' is distinct from 'null'::jsonb then raise exception 'Accepted evidence mismatch'; end if;
  if not exists(select 1 from app_private.notification_delivery_state x where x.delivery_id=did and x.delivery_status='SENT' and x.provider_reference is null and x.attempt_count=1) then raise exception 'Live accepted projection mismatch'; end if;
  if app_private.notification_manual_resend_failure(i,did,aid) is distinct from 'ALREADY_ACCEPTED' then raise exception 'Accepted resend allowed'; end if;
  if app_private.record_notify_lk_test_outcome(i,aid,'ACCEPTED')->'created' is distinct from 'false'::jsonb then raise exception 'Outcome replay mismatch'; end if;
  begin perform app_private.record_notify_lk_test_outcome(i,aid,'UNKNOWN'); raise exception 'Conflicting outcome accepted'; exception when invalid_parameter_value then null; end;
  p:=app_private.get_notification_details(i,did);
  if p->>'dispatch_mode' is distinct from 'NOTIFY_LK' or p->>'delivery_status' is distinct from 'SENT' or p?'destination' or p?'message_body' then raise exception 'Detail mode/privacy mismatch'; end if;
 else
  perform app_private.record_notify_lk_test_outcome(i,aid,'UNKNOWN');
  if not exists(select 1 from app_private.notification_delivery_state x where x.delivery_id=did and x.delivery_status='FAILED' and x.failure_code='OUTCOME_UNCERTAIN') or app_private.notification_dispatch_eligible(i,did) then raise exception 'Uncertain outcome not fenced'; end if;
 end if;
 end loop;
 -- A third valid fresh event is not authorized after the configured budget.
 p:=public.class_operation(i,'CREATE_SESSION',jsonb_build_object('class_id',c,'starts_at',(d+4)::text||'T10:00:00+05:30','ends_at',(d+4)::text||'T11:00:00+05:30','venue_name','Synthetic Hall'));
 sid:=(p->>'id')::uuid;
 perform public.class_operation(i,'CANCEL_SESSION',jsonb_build_object('class_id',c,'session_id',sid,'reason','Budget test cancellation'));
 select x.id into strict did2 from app_private.notification_deliveries x join app_private.notification_events e on e.id=x.event_id
 join public.session_change_history h on h.id=e.source_id where x.institute_id=i and x.student_id=s1 and h.session_id=sid and x.initial_status='QUEUED';
 if app_private.claim_notify_lk_test_delivery(i,did2)->>'status' is distinct from 'NOT_AUTHORIZED' then raise exception 'Budget exceeded'; end if;
 perform app_private.disable_notify_lk_test(i);
 if app_private.claim_notify_lk_test_delivery(i,did2)->>'status' is distinct from 'NOT_AUTHORIZED' then raise exception 'Disabled test sent'; end if;
 if (select count(*) from app_private.notification_dispatch_attempts where institute_id=i and dispatch_mode='NOTIFY_LK')<>2
 or exists(select 1 from app_private.notification_simulator_runs where institute_id=i)
 or exists(select 1 from app_private.notification_dispatch_outcomes where institute_id=i) then raise exception 'Dispatch evidence mismatch'; end if;
 if has_function_privilege('authenticated','app_private.claim_notify_lk_test_delivery(uuid,uuid)','EXECUTE')
 or has_function_privilege('anon','app_private.record_notify_lk_test_outcome(uuid,uuid,text)','EXECUTE')
 or has_table_privilege('authenticated','app_private.notification_live_test_config','SELECT')
 or has_table_privilege('anon','app_private.notification_live_outcomes','SELECT') then raise exception 'Live data exposed'; end if;
 raise sqlstate 'PZ001';
 exception when sqlstate 'PZ001' then null; end;
 -- Setup remains in the disposable clone; all second-stage changes rolled back.
 if not exists(select 1 from app_private.notification_live_test_config cfg where cfg.institute_id=i and cfg.disabled_at is null)
 or exists(select 1 from app_private.notification_dispatch_attempts where institute_id=i)
 or exists(select 1 from app_private.notification_live_outcomes where institute_id=i)
 or exists(select 1 from app_private.notification_queue_events where institute_id=i)
 or (select count(*) from app_private.notification_events where institute_id=i)<>2 then raise exception 'Live stage rollback failed'; end if;
end
$live$;
select 'PASS: committed activation cutoff, same-transaction rejection, live fence, mode isolation, one-shot payload, outcome projection, budget, rollback and grants' as result;
