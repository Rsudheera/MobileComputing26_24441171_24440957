-- MSG-03.4 / 03.5: extend the verified MSG-02.1 rollback fixture.
-- No external requests, no real provider data. Test helper only.
create function pg_temp.apply_msg_callback(p jsonb) returns jsonb
language sql as $$
 select app_private.process_simulated_notification_callback((p->>'institute_id')::uuid,(p->>'attempt_id')::uuid,
 p->>'provider_reference',(p->>'callback_event_id')::uuid,p->>'reported_status',(p->>'event_epoch')::bigint,p->>'signature')
$$;
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; ib uuid:=current_setting('attclose.ib')::uuid;
 present_d uuid; absent_d uuid; pay_d uuid; q jsonb; sim jsonb; again jsonb; aid uuid; bid uuid;
 sent jsonb; delivered jsonb; failed jsonb; cb jsonb; receipt jsonb; changed jsonb; scenario text; expected text; err text;
 fake_epoch bigint; fake_id uuid; sig text; key_bytes bytea; ref text;
begin
 if current_database()<>'cls02_ci' or (select count(*) from app_private.notification_events)<>9 then raise exception 'MSG simulation CI fixture missing'; end if;
 select d.id into present_d from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.institute_id=i and e.event_type='ATTENDANCE_PRESENT' and d.initial_status='QUEUED';
 select d.id into absent_d from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.institute_id=i and e.event_type='ATTENDANCE_ABSENT' and d.initial_status='QUEUED';
 select d.id into pay_d from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.institute_id=i and e.event_type='PAYMENT_CONFIRMED' and d.initial_status='QUEUED';
 if num_nonnulls(present_d,absent_d,pay_d)<>3 then raise exception 'Expected simulation sources missing'; end if;
 perform set_config('msgsim.audit',(select count(*)::text from public.audit_events),true);
 perform set_config('msgsim.events',(select jsonb_agg(to_jsonb(x) order by x.id)::text from app_private.notification_events x),true);
 perform set_config('msgsim.deliveries',(select jsonb_agg(to_jsonb(x) order by x.id)::text from app_private.notification_deliveries x),true);
 -- Each scenario runs independently, rolls back, and leaves no attempt.
 foreach scenario in array array['TEMPORARY_REJECTION','PERMANENT_REJECTION','INSUFFICIENT_BALANCE','TIMEOUT'] loop
 begin
  q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),present_d);
  if q->>'status'<>'RESERVED' then raise exception 'Scenario reservation failed'; end if;
  sim:=app_private.simulate_notification_dispatch(i,(q->>'reservation_id')::uuid,scenario);
  expected:=case scenario when 'TEMPORARY_REJECTION' then 'REJECTED_RETRYABLE' when 'TIMEOUT' then 'UNKNOWN' else 'REJECTED_FINAL' end;
  if sim->>'status'<>'SIMULATED' or sim->>'outcome'<>expected or sim->'external_delivery_allowed' is distinct from 'false'::jsonb
  or sim->'provider_reference' is distinct from 'null'::jsonb or sim?'callback_key' or sim?'destination' or sim?'message_body' then raise exception 'Scenario result mismatch: %',scenario; end if;
  if scenario='TEMPORARY_REJECTION' and (sim->>'retry_at')::timestamptz<=clock_timestamp() then raise exception 'Temporary rejection retry absent'; end if;
  if scenario<>'TEMPORARY_REJECTION' and sim->'retry_at' is distinct from 'null'::jsonb then raise exception 'Terminal/uncertain outcome retryable'; end if;
  if scenario='INSUFFICIENT_BALANCE' and not exists(select 1 from app_private.notification_delivery_state where delivery_id=present_d and delivery_status='FAILED' and failure_code='INSUFFICIENT_BALANCE') then raise exception 'Balance failure not visible'; end if;
  if scenario='TIMEOUT' and not exists(select 1 from app_private.notification_delivery_state where delivery_id=present_d and delivery_status='FAILED' and failure_code='OUTCOME_UNCERTAIN') then raise exception 'Timeout not fenced'; end if;
  again:=app_private.simulate_notification_dispatch(i,(q->>'reservation_id')::uuid,scenario);
  if again is distinct from (sim||jsonb_build_object('status','EXISTING','created',false)) then raise exception 'Simulation exact replay mismatch'; end if;
  begin perform app_private.simulate_notification_dispatch(i,(q->>'reservation_id')::uuid,'ACCEPTED'); raise exception 'Conflicting simulation accepted'; exception when invalid_parameter_value then get stacked diagnostics err=pg_exception_detail; if err is distinct from 'NOTIFICATION_SIMULATION_CONFLICT' then raise; end if; end;
  raise sqlstate 'P0002';
 exception when no_data_found then null; end;
 end loop;
 if exists(select 1 from app_private.notification_dispatch_attempts) or exists(select 1 from app_private.notification_simulator_runs) then raise exception 'Scenario rollback leaked attempt'; end if;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),pay_d);
 if q->>'status'<>'BLOCKED' or q->>'failure_code'<>'RECIPIENT_CHANGED' then raise exception 'Revoked contact simulation not blocked'; end if;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),present_d);
 sim:=app_private.simulate_notification_dispatch(i,(q->>'reservation_id')::uuid,'ACCEPTED'); aid:=(sim->>'attempt_id')::uuid;
 ref:=sim->>'provider_reference';
 if sim->>'status'<>'SIMULATED' or sim->>'outcome'<>'ACCEPTED' or ref<>'SIM-'||upper(replace(aid::text,'-','')) or sim?'callback_key' then raise exception 'Simulator acceptance mismatch'; end if;
 if not exists(select 1 from app_private.notification_delivery_state where delivery_id=present_d and delivery_status='SENT' and attempt_count=1 and provider_reference=ref) then raise exception 'Acceptance confused with delivery'; end if;
 sent:=app_private.build_simulated_notification_callback(i,aid,gen_random_uuid(),'SENT');
 cb:=pg_temp.apply_msg_callback(sent);
 if cb->>'disposition'<>'NO_CHANGE' or cb?'signature' or cb?'callback_key' then raise exception 'Sent callback mismatch'; end if;
 delivered:=app_private.build_simulated_notification_callback(i,aid,gen_random_uuid(),'DELIVERED');
 -- Authentication must precede dedup and state changes.
 begin perform pg_temp.apply_msg_callback(delivered||jsonb_build_object('signature',repeat('0',64))); raise exception 'Forged signature accepted'; exception when insufficient_privilege then get stacked diagnostics err=pg_exception_detail; if err is distinct from 'NOTIFICATION_CALLBACK_UNAUTHENTICATED' then raise; end if; end;
 begin perform pg_temp.apply_msg_callback(delivered||jsonb_build_object('reported_status','FAILED')); raise exception 'Tampered status accepted'; exception when insufficient_privilege then null; end;
 begin perform pg_temp.apply_msg_callback(delivered||jsonb_build_object('institute_id',ib)); raise exception 'Cross tenant callback accepted'; exception when insufficient_privilege then null; end;
 begin perform pg_temp.apply_msg_callback(delivered||jsonb_build_object('provider_reference','SIM-'||repeat('F',32))); raise exception 'Wrong provider reference accepted'; exception when insufficient_privilege then null; end;
 -- A correctly signed but stale/future event cannot insert a callback.
 select x.callback_key into key_bytes from app_private.notification_simulator_runs x where x.institute_id=i and x.attempt_id=aid;
 fake_id:=gen_random_uuid(); fake_epoch:=floor(extract(epoch from clock_timestamp()))::bigint-301;
 sig:=encode(app_private.notification_simulator_signature(i,aid,ref,fake_id,'DELIVERED',fake_epoch,key_bytes),'hex');
 begin perform app_private.process_simulated_notification_callback(i,aid,ref,fake_id,'DELIVERED',fake_epoch,sig); raise exception 'Expired callback accepted'; exception when invalid_parameter_value then get stacked diagnostics err=pg_exception_detail; if err is distinct from 'NOTIFICATION_CALLBACK_EXPIRED' then raise; end if; end;
 fake_epoch:=floor(extract(epoch from clock_timestamp()))::bigint+60;
 sig:=encode(app_private.notification_simulator_signature(i,aid,ref,fake_id,'DELIVERED',fake_epoch,key_bytes),'hex');
 begin perform app_private.process_simulated_notification_callback(i,aid,ref,fake_id,'DELIVERED',fake_epoch,sig); raise exception 'Future callback accepted'; exception when invalid_parameter_value then get stacked diagnostics err=pg_exception_detail; if err is distinct from 'NOTIFICATION_CALLBACK_EXPIRED' then raise; end if; end;
 receipt:=pg_temp.apply_msg_callback(delivered);
 if receipt->>'status'<>'RECORDED' or receipt->>'disposition'<>'APPLIED' or receipt->'created' is distinct from 'true'::jsonb then raise exception 'Delivered callback not applied'; end if;
 again:=pg_temp.apply_msg_callback(delivered);
 if again is distinct from (receipt||jsonb_build_object('status','EXISTING','created',false)) then raise exception 'Exact callback replay mismatch'; end if;
 -- Even a replay requires authentication.
 begin perform pg_temp.apply_msg_callback(delivered||jsonb_build_object('signature',repeat('0',64))); raise exception 'Forged replay accepted'; exception when insufficient_privilege then null; end;
 changed:=app_private.build_simulated_notification_callback(i,aid,(delivered->>'callback_event_id')::uuid,'FAILED');
 begin perform pg_temp.apply_msg_callback(changed); raise exception 'Signed conflicting event ID accepted'; exception when invalid_parameter_value then get stacked diagnostics err=pg_exception_detail; if err is distinct from 'NOTIFICATION_CALLBACK_CONFLICT' then raise; end if; end;
 cb:=pg_temp.apply_msg_callback(app_private.build_simulated_notification_callback(i,aid,gen_random_uuid(),'SENT'));
 if cb->>'disposition'<>'IGNORED_TERMINAL' then raise exception 'Late sent regressed delivered'; end if;
 cb:=pg_temp.apply_msg_callback(app_private.build_simulated_notification_callback(i,aid,gen_random_uuid(),'FAILED'));
 if cb->>'disposition'<>'IGNORED_TERMINAL' then raise exception 'Conflicting terminal callback regressed delivered'; end if;
 cb:=pg_temp.apply_msg_callback(app_private.build_simulated_notification_callback(i,aid,gen_random_uuid(),'DELIVERED'));
 if cb->>'disposition'<>'NO_CHANGE' then raise exception 'Second delivered transition applied'; end if;
 if not exists(select 1 from app_private.notification_delivery_state where delivery_id=present_d and delivery_status='DELIVERED' and failure_code is null and attempt_count=1) then raise exception 'Delivered projection mismatch'; end if;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),present_d);
 if q->>'status'<>'NO_WORK' then raise exception 'Delivered notification retryable'; end if;
 -- Provider accepted then reports final delivery failure; acceptance fence
 -- remains even though history displays FAILED.
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),absent_d);
 sim:=app_private.simulate_notification_dispatch(i,(q->>'reservation_id')::uuid,'ACCEPTED'); bid:=(sim->>'attempt_id')::uuid;
 failed:=app_private.build_simulated_notification_callback(i,bid,gen_random_uuid(),'FAILED');
 cb:=pg_temp.apply_msg_callback(failed);
 if cb->>'disposition'<>'APPLIED' then raise exception 'Delivery failure not applied'; end if;
 cb:=pg_temp.apply_msg_callback(app_private.build_simulated_notification_callback(i,bid,gen_random_uuid(),'DELIVERED'));
 if cb->>'disposition'<>'IGNORED_TERMINAL' then raise exception 'Late conflicting callback accepted'; end if;
 if not exists(select 1 from app_private.notification_delivery_state where delivery_id=absent_d and delivery_status='FAILED' and failure_code='PROVIDER_DELIVERY_FAILED' and attempt_count=1) then raise exception 'Provider delivery failure hidden'; end if;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),absent_d);
 if q->>'status'<>'NO_WORK' then raise exception 'Accepted then failed delivery retryable'; end if;
 if app_private.notification_manual_resend_failure(i,absent_d,bid) is distinct from 'ALREADY_ACCEPTED' then raise exception 'Accepted provider delivery failure permitted resend'; end if;
 perform set_config('msgsim.present',present_d::text,true); perform set_config('msgsim.absent',absent_d::text,true);
 if (select count(*) from app_private.notification_simulator_runs)<>2
 or (select count(*) from app_private.notification_simulator_callbacks)<>7
 or (select count(*) from app_private.notification_simulator_callbacks where disposition='APPLIED')<>2
 or (select count(*) from app_private.notification_dispatch_attempts)<>2
 or (select count(*) from app_private.notification_dispatch_outcomes)<>2 then raise exception 'Simulation reconciliation mismatch'; end if;
 begin update app_private.notification_simulator_callbacks set disposition='NO_CHANGE'; raise exception 'Callback mutable'; exception when object_not_in_prerequisite_state then null; end;
 begin delete from app_private.notification_simulator_runs; raise exception 'Simulator receipt deletable'; exception when object_not_in_prerequisite_state then null; end;
end $$;
set local role authenticated;
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; p jsonb;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 p:=public.get_notification_details(i,current_setting('msgsim.present')::uuid);
 if p->>'delivery_status'<>'DELIVERED' or p->>'attempt_count'<>'1' or p->'can_request_resend' is distinct from 'false'::jsonb or p?'callback_key' or p?'signature' then raise exception 'Delivered detail mismatch'; end if;
 p:=public.get_notification_details(i,current_setting('msgsim.absent')::uuid);
 if p->>'delivery_status'<>'FAILED' or p->>'failure_code'<>'PROVIDER_DELIVERY_FAILED' or p->'can_request_resend' is distinct from 'false'::jsonb then raise exception 'Failed delivery detail mismatch'; end if;
 begin perform app_private.simulate_notification_dispatch(i,gen_random_uuid(),'ACCEPTED'); raise exception 'Client simulation allowed'; exception when insufficient_privilege then null; end;
 begin perform app_private.build_simulated_notification_callback(i,gen_random_uuid(),gen_random_uuid(),'DELIVERED'); raise exception 'Client signature allowed'; exception when insufficient_privilege then null; end;
 begin perform app_private.process_simulated_notification_callback(i,gen_random_uuid(),'SIM-'||repeat('F',32),gen_random_uuid(),'DELIVERED',1800000000,repeat('0',64)); raise exception 'Client callback allowed'; exception when insufficient_privilege then null; end;
 begin perform 1 from app_private.notification_simulator_runs; raise exception 'Client simulator key read allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if (select jsonb_agg(to_jsonb(x) order by x.id) from app_private.notification_events x) is distinct from current_setting('msgsim.events')::jsonb
 or (select jsonb_agg(to_jsonb(x) order by x.id) from app_private.notification_deliveries x) is distinct from current_setting('msgsim.deliveries')::jsonb
 or (select count(*)::text from public.audit_events)<>current_setting('msgsim.audit')
 or exists(select 1 from app_private.notification_manual_resends)
 or has_function_privilege('anon','app_private.simulate_notification_dispatch(uuid,uuid,text)','EXECUTE')
 or has_function_privilege('authenticated','app_private.process_simulated_notification_callback(uuid,uuid,text,uuid,text,bigint,text)','EXECUTE')
 or has_table_privilege('authenticated','app_private.notification_simulator_runs','SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
 or has_table_privilege('anon','app_private.notification_simulator_callbacks','SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
 or exists(select 1 from pg_class where oid in ('app_private.notification_simulator_runs'::regclass,'app_private.notification_simulator_callbacks'::regclass) and not relrowsecurity)
 then raise exception 'Simulator evidence or grants mismatch'; end if;
end $$;
select 'MSG-03.4/03.5 simulation and signed callback assertions completed' as test_result;
rollback;
