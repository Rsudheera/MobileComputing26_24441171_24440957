-- MSG-04.3 / 04.4: append to the reviewed MSG-02.1 rollback fixture.
-- Exercise actual business RPCs with the explicit trusted capture contract.
-- No production producer hooks, historical bulk replay, external sends or hosted writes.
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; sa2 uuid:=current_setting('attclose.sa2')::uuid;
begin
 if current_database()<>'cls02_ci' or (select count(*) from app_private.notification_events)<>9
 or exists(select 1 from app_private.notification_simulation_schedules) then raise exception 'MSG integration CI fixture missing'; end if;
 -- Restore the intentionally invalid rendering fixture's class name; its failed
 -- captured intent must remain failed. Add a designated payment contact for A2.
 update public.classes set name='Synthetic A' where id=current_setting('attclose.class')::uuid;
 update public.students set phone_e164='+94700000003' where id=sa2;
 insert into public.student_notification_recipients(institute_id,student_id,purpose,recipient_type,channel,destination,permission_status,contact_verified_at,contact_verified_by_membership_id)
 values(i,sa2,'PAYMENT','STUDENT','SMS','+94700000003','NOT_REQUIRED',clock_timestamp(),current_setting('attclose.ma')::uuid);
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
end $$;
-- The shared fixture checked all deferred constraints immediately. Restore
-- the payment constraints' normal transaction semantics for a new payment.
set constraints public.payment_header_total_check, public.payment_item_total_check deferred;
-- Trusted integration transaction calls the same permission-checked business
-- RPCs as the client. Capture is intentionally called only by the DB producer.
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; ib uuid:=current_setting('attclose.ib')::uuid;
 sa2 uuid:=current_setting('attclose.sa2')::uuid; ca uuid:=current_setting('attclose.class')::uuid;
 o uuid:=current_setting('attclose.today_o2')::uuid; sid uuid:=current_setting('attclose.today_session')::uuid;
 cancel_sid uuid:=current_setting('attclose.session')::uuid; move_sid uuid:=current_setting('attclose.uncovered')::uuid;
 req uuid:=gen_random_uuid(); pay uuid; qr uuid; ch uuid; mh uuid; replacement uuid;
 p jsonb; q jsonb; c jsonb; replay jsonb; starts timestamptz; ends timestamptz;
 n bigint; a bigint; b bigint; source_rec record;
begin
 select count(*) into n from app_private.notification_events;
 select count(*) into a from public.payment_transactions;
 select count(*) into b from public.audit_events;
 -- Test atomic source + capture rollback before any scheduler can see it.
 begin
  p:=public.record_cash_payment(i,sa2,array[o],req,2000);
  if p->>'status' is distinct from 'CREATED' then raise exception 'Payment rollback setup failed'; end if;
  pay:=(p->'transaction'->>'id')::uuid;
  c:=app_private.capture_notification_event(i,'PAYMENT_CONFIRMED',pay);
  if c->'summary'->>'queued_count' is distinct from '1' then raise exception 'Payment rollback capture failed'; end if;
  raise sqlstate 'PZ001';
 exception when sqlstate 'PZ001' then null;
 end;
 if (select count(*) from public.payment_transactions)<>a or (select count(*) from app_private.notification_events)<>n
 or (select count(*) from public.audit_events)<>b or exists(select 1 from public.payment_transactions where institute_id=i and idempotency_key=req)
 or exists(select 1 from public.payment_allocations where obligation_id=o) then raise exception 'Atomic capture rollback leaked source/evidence'; end if;
 p:=public.record_cash_payment(i,sa2,array[o],req,2000);
 if p->>'status' is distinct from 'CREATED' then raise exception 'Payment source creation failed'; end if;
 pay:=(p->'transaction'->>'id')::uuid;
 if pay is null or not exists(select 1 from public.payment_allocations where institute_id=i and transaction_id=pay and obligation_id=o and amount=2000) then raise exception 'Payment source allocation missing'; end if;
 c:=app_private.capture_notification_event(i,'PAYMENT_CONFIRMED',pay);
 if c->'summary'->>'queued_count' is distinct from '1' or c->>'status' not in ('CAPTURED','EXISTING') then raise exception 'Payment capture failed'; end if;
 p:=public.record_cash_payment(i,sa2,array[o],req,2000);
 if p->'transaction'->>'id' is distinct from pay::text then raise exception 'Payment replay changed source'; end if;
 replay:=app_private.capture_notification_event(i,'PAYMENT_CONFIRMED',pay);
 if replay is distinct from (c||jsonb_build_object('status','EXISTING','created',false)) then raise exception 'Payment capture replay changed'; end if;
 perform set_config('msge2e.pay',pay::text,true);
 -- Real QR check-in using the freshly settled obligation and existing guardian.
 p:=public.issue_class_card(i,o);
 q:=public.record_card_attendance(i,ca,sid,p->>'qr_token','QR_SCAN');
 if q->>'status' is distinct from 'RECORDED' then raise exception 'QR source creation failed'; end if;
 select id into qr from app_private.attendance_records where institute_id=i and session_id=sid and student_id=sa2 and status='PRESENT';
 if qr is null then raise exception 'QR source missing'; end if;
 c:=app_private.capture_notification_event(i,'ATTENDANCE_PRESENT',qr);
 if c->'summary'->>'queued_count' is distinct from '1' then raise exception 'QR capture failed'; end if;
 perform set_config('msge2e.qr',qr::text,true);
 -- Existing public session write API returns session id (not history id).
 -- Resolve the exact new immutable change row while still in the transaction.
 p:=public.class_operation(i,'CANCEL_SESSION',jsonb_build_object('class_id',ca,'session_id',cancel_sid,'reason','Synthetic cancellation integration'));
 if p->>'id' is distinct from cancel_sid::text then raise exception 'Cancellation source creation failed'; end if;
 select id into ch from public.session_change_history where institute_id=i and session_id=cancel_sid and change_type='CANCEL';
 if ch is null then raise exception 'Cancellation change source missing'; end if;
 c:=app_private.capture_notification_event(i,'SESSION_CANCELLED',ch);
 if c->'summary'->>'queued_count' is distinct from '1' then raise exception 'Cancellation capture failed'; end if;
 perform set_config('msge2e.cancel',ch::text,true);
 select starts_at+interval '1 day',ends_at+interval '1 day' into starts,ends from public.sessions where id=move_sid;
 p:=public.class_operation(i,'RESCHEDULE_SESSION',jsonb_build_object('class_id',ca,'session_id',move_sid,'reason','Synthetic rescheduling integration',
  'starts_at',to_char(starts at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS"Z"'),
  'ends_at',to_char(ends at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS"Z"'),'venue_name','Synthetic integration room'));
 replacement:=(p->>'id')::uuid;
 select id into mh from public.session_change_history where institute_id=i and session_id=move_sid and change_type='RESCHEDULE';
 if mh is null or replacement is null or not exists(select 1 from public.sessions where id=replacement and rescheduled_from_session_id=move_sid and status='SCHEDULED') then raise exception 'Reschedule source/replacement missing'; end if;
 c:=app_private.capture_notification_event(i,'SESSION_RESCHEDULED',mh);
 if c->'summary'->>'queued_count' is distinct from '1' then raise exception 'Reschedule capture failed'; end if;
 perform set_config('msge2e.move',mh::text,true);
 -- Absence comes from the real finalization RPC in the shared fixture.
 select e.source_id into ch from app_private.notification_events e join app_private.notification_deliveries d on d.event_id=e.id
 where e.institute_id=i and e.event_type='ATTENDANCE_ABSENT' and d.initial_status='QUEUED';
 if ch is null or not exists(select 1 from app_private.attendance_records a join app_private.session_finalizations f on f.institute_id=a.institute_id and f.session_id=a.session_id and f.finalised_at=a.recorded_at where a.id=ch and a.status='ABSENT') then raise exception 'Finalized absence source missing'; end if;
 perform set_config('msge2e.absent',ch::text,true);
 -- Verify stable capture replays and tenant isolation for all five real sources.
 for source_rec in select * from (values ('PAYMENT_CONFIRMED',pay),('ATTENDANCE_PRESENT',qr),('ATTENDANCE_ABSENT',ch),('SESSION_CANCELLED',current_setting('msge2e.cancel')::uuid),('SESSION_RESCHEDULED',mh)) v(kind,source_id)
 loop
  replay:=app_private.capture_notification_event(i,source_rec.kind,source_rec.source_id);
  if replay->>'status' is distinct from 'EXISTING' or replay->'created' is distinct from 'false'::jsonb or replay->'summary'->>'queued_count' is distinct from '1' then raise exception 'Source replay mismatch: %',source_rec.kind; end if;
  begin perform app_private.capture_notification_event(ib,source_rec.kind,source_rec.source_id); raise exception 'Foreign source accepted'; exception when invalid_parameter_value then null; end;
 end loop;
 if (select count(*) from app_private.notification_events)<>n+4 then raise exception 'Producer replay duplicated event'; end if;
 -- Snapshot exact authoritative records before processing. No business rows or
 -- immutable notification evidence may be changed by queue/worker/callback.
 perform set_config('msge2e.business',(select jsonb_build_object('payments',(select jsonb_agg(to_jsonb(t) order by t.id) from public.payment_transactions t),
 'allocations',(select jsonb_agg(to_jsonb(t) order by t.id) from public.payment_allocations t),
 'attendance',(select jsonb_agg(to_jsonb(t) order by t.id) from app_private.attendance_records t),
 'sessions',(select jsonb_agg(to_jsonb(t) order by t.id) from public.sessions t),
 'changes',(select jsonb_agg(to_jsonb(t) order by t.id) from public.session_change_history t),
 'audit',(select count(*) from public.audit_events))::text),true);
 perform set_config('msge2e.events',(select jsonb_agg(to_jsonb(t) order by t.id)::text from app_private.notification_events t),true);
 perform set_config('msge2e.deliveries',(select jsonb_agg(to_jsonb(t) order by t.id)::text from app_private.notification_deliveries t),true);
end $$;
-- Validate the complete newly allocated payment before dispatching any intent.
set constraints public.payment_header_total_check, public.payment_item_total_check immediate;
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; ib uuid:=current_setting('attclose.ib')::uuid;
 p jsonb; q jsonb; k integer; drained boolean:=false; row_rec record; envelope jsonb; receipt jsonb; repeated jsonb; reported text; n bigint;
begin
 p:=app_private.run_notification_simulation_scheduler_tick();
 if p->>'status' is distinct from 'NO_DUE' then raise exception 'Scheduler unexpectedly enabled'; end if;
 perform app_private.configure_notification_simulation_schedule(i,true,60);
 -- Roll back a scheduled tick and confirm no reservation, attempt or cadence leaked.
 begin
  p:=app_private.run_notification_simulation_scheduler_tick();
  if p->>'status' not in ('BLOCKED','SIMULATED') then raise exception 'Rollback tick did not process work'; end if;
  raise sqlstate 'PZ001';
 exception when sqlstate 'PZ001' then null;
 end;
 if exists(select 1 from app_private.notification_queue_events) or exists(select 1 from app_private.notification_dispatch_attempts)
 or not exists(select 1 from app_private.notification_simulation_schedules where institute_id=i and run_count=0) then raise exception 'Scheduler rollback leaked work'; end if;
 -- Advance only the operational schedule to avoid wall-clock sleep in CI.
 for k in 1..16 loop
  update app_private.notification_simulation_schedules set next_run_at=clock_timestamp()-interval '1 second' where institute_id=i;
  p:=app_private.run_notification_simulation_scheduler_tick();
  if p->>'institute_id' is distinct from i::text or p->'external_delivery_allowed' is distinct from 'false'::jsonb then raise exception 'Unsafe scheduler outcome'; end if;
  if p->>'status'='NO_WORK' then drained:=true; exit; end if;
  if p->>'status' not in ('SIMULATED','BLOCKED') then raise exception 'Unexpected scheduler result: %',p->>'status'; end if;
 end loop;
 if not drained or exists(select 1 from app_private.notification_simulator_callbacks) then raise exception 'Queue not drained or automatic callback fabricated'; end if;
 -- All five supported event types from real source APIs must reach SENT first,
 -- then signed callbacks produce DELIVERED (one explicit provider failure).
 for row_rec in select e.event_type,e.source_id,d.id as delivery_id,a.id as attempt_id
 from app_private.notification_events e join app_private.notification_deliveries d on d.event_id=e.id and d.institute_id=e.institute_id
 left join app_private.notification_dispatch_attempts a on a.delivery_id=d.id and a.institute_id=d.institute_id
 where e.institute_id=i and e.source_id in (current_setting('msge2e.pay')::uuid,current_setting('msge2e.qr')::uuid,current_setting('msge2e.absent')::uuid,current_setting('msge2e.cancel')::uuid,current_setting('msge2e.move')::uuid) and d.initial_status='QUEUED'
 loop
  if row_rec.attempt_id is null or not exists(select 1 from app_private.notification_delivery_state where delivery_id=row_rec.delivery_id and delivery_status='SENT' and attempt_count=1 and provider_reference like 'SIM-%') then raise exception 'Source did not reach simulated SENT: %',row_rec.event_type; end if;
  reported:=(case when row_rec.event_type='SESSION_RESCHEDULED' then 'FAILED' else 'DELIVERED' end);
  envelope:=app_private.build_simulated_notification_callback(i,row_rec.attempt_id,gen_random_uuid(),reported);
  receipt:=app_private.process_simulated_notification_callback(i,row_rec.attempt_id,envelope->>'provider_reference',(envelope->>'callback_event_id')::uuid,reported,(envelope->>'event_epoch')::bigint,envelope->>'signature');
  repeated:=app_private.process_simulated_notification_callback(i,row_rec.attempt_id,envelope->>'provider_reference',(envelope->>'callback_event_id')::uuid,reported,(envelope->>'event_epoch')::bigint,envelope->>'signature');
  if receipt->>'disposition' is distinct from 'APPLIED' or receipt->'external_delivery_allowed' is distinct from 'false'::jsonb or repeated is distinct from (receipt||jsonb_build_object('status','EXISTING','created',false)) then raise exception 'Signed callback replay mismatch'; end if;
  if not exists(select 1 from app_private.notification_delivery_state where delivery_id=row_rec.delivery_id and delivery_status=reported and attempt_count=1) then raise exception 'Callback state mismatch'; end if;
 end loop;
 if (select count(*) from app_private.notification_simulator_callbacks)<>5
 or exists(select 1 from app_private.notification_dispatch_attempts where institute_id=ib)
 or exists(select 1 from app_private.notification_dispatch_attempts a join app_private.notification_deliveries d on d.id=a.delivery_id where d.initial_status<>'QUEUED') then raise exception 'Unexpected callbacks, foreign dispatch or invalid initial state'; end if;
 -- Revoked original payment must never dispatch, even though capture was queued.
 if not exists(select 1 from app_private.notification_queue_events where action='BLOCKED' and failure_code='RECIPIENT_CHANGED') then raise exception 'Revoked recipient not blocked'; end if;
 if (select jsonb_agg(to_jsonb(t) order by t.id) from app_private.notification_events t) is distinct from current_setting('msge2e.events')::jsonb
 or (select jsonb_agg(to_jsonb(t) order by t.id) from app_private.notification_deliveries t) is distinct from current_setting('msge2e.deliveries')::jsonb
 or (select jsonb_build_object('payments',(select jsonb_agg(to_jsonb(t) order by t.id) from public.payment_transactions t),
 'allocations',(select jsonb_agg(to_jsonb(t) order by t.id) from public.payment_allocations t),
 'attendance',(select jsonb_agg(to_jsonb(t) order by t.id) from app_private.attendance_records t),
 'sessions',(select jsonb_agg(to_jsonb(t) order by t.id) from public.sessions t),
 'changes',(select jsonb_agg(to_jsonb(t) order by t.id) from public.session_change_history t),
 'audit',(select count(*) from public.audit_events))) is distinct from current_setting('msge2e.business')::jsonb then raise exception 'Simulation modified business or captured evidence'; end if;
 perform app_private.configure_notification_simulation_schedule(i,false,60);
end $$;
-- Owner-facing history must reflect terminal outcomes without exposing payloads.
set local role authenticated;
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; ib uuid:=current_setting('attclose.ib')::uuid;
 lo text:=(clock_timestamp() at time zone 'Asia/Colombo')::date::text;
 hi text:=((clock_timestamp() at time zone 'Asia/Colombo')::date+1)::text; p jsonb; d jsonb; src text; expected text;
begin
 -- Use a two-day lower window for a fixture crossing local midnight.
 lo:=((lo::date)-1)::text;
 foreach src in array array['pay','qr','absent','cancel','move'] loop
  expected:=(case when src='move' then 'FAILED' else 'DELIVERED' end);
  p:=public.list_notification_history(i,lo,hi,target_source_id=>current_setting('msge2e.'||src)::uuid,status_filter=>expected);
  if p->'summary'->>'delivery_count' is distinct from '1' or jsonb_array_length(p->'items')<>1 then raise exception 'History terminal source missing: %',src; end if;
  d:=public.get_notification_details(i,(p->'items'->0->>'delivery_id')::uuid);
  if d->>'delivery_status' is distinct from expected or d->>'attempt_count' is distinct from '1'
   or d?'destination' or d?'message_body' or d?'recipient_snapshot' or d?'callback_key'
   or d->>'destination_masked' !~ '^[*]{3}[0-9]{4}$' then raise exception 'History status/privacy mismatch'; end if;
 end loop;
 begin perform public.list_notification_history(ib,lo,hi); raise exception 'Foreign history allowed'; exception when insufficient_privilege then null; end;
 begin perform app_private.capture_notification_event(i,'PAYMENT_CONFIRMED',current_setting('msge2e.pay')::uuid); raise exception 'Client capture allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
select 'MSG-04.3/04.4 integrated simulation and source contract assertions completed' as test_result;
rollback;
