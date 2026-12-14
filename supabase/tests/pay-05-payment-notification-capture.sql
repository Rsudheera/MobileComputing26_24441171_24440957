-- PAY-05.1: run after the setup prefix of PAY-03.3, in its rollback transaction.
do $$
declare i uuid:=current_setting('payrpc.ia')::uuid; ib uuid:=current_setting('payrpc.ib')::uuid;
 sa uuid:=current_setting('payrpc.sa')::uuid; sb uuid:=current_setting('payrpc.sb')::uuid;
 mb uuid; legacy uuid; k uuid:=gen_random_uuid(); o uuid:=current_setting('payrpc.ob')::uuid;
begin
 if current_database()<>'cls02_ci' or exists(select 1 from public.payment_transactions) or exists(select 1 from app_private.notification_events) then raise exception 'PAY-05 fixture missing'; end if;
 update public.students set phone_e164='+94700000001' where id=sa;
 insert into public.student_notification_recipients(institute_id,student_id,purpose,recipient_type,channel,destination,permission_status,contact_verified_at,contact_verified_by_membership_id)
 values(i,sa,'PAYMENT','STUDENT','SMS','+94700000001','NOT_REQUIRED',clock_timestamp(),current_setting('payrpc.ma')::uuid);
 -- Pre-hook historical receipt fixture, created by trusted SQL only.
 select id into mb from public.institute_memberships where institute_id=ib and role='OWNER_ADMIN';
 insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount)
 values(ib,sb,mb,k,9000) returning id into legacy;
 insert into public.payment_allocations(institute_id,student_id,transaction_id,obligation_id,amount)
 values(ib,sb,legacy,o,9000);
 perform set_config('paymsg.legacy',legacy::text,true); perform set_config('paymsg.legacy_key',k::text,true);
 perform set_config('paymsg.key',gen_random_uuid()::text,true);
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
end $$;
-- Unexpected intent persistence failure must not leave an unaudited/partially
-- settled payment, or be mistaken for a provider delivery failure.
alter table app_private.notification_events add constraint paymsg_force_capture_failure check(event_type<>'PAYMENT_CONFIRMED') not valid;
set local role authenticated;
do $$
declare i uuid:=current_setting('payrpc.ia')::uuid; s uuid:=current_setting('payrpc.sa')::uuid; err text;
begin
 begin
  perform public.record_cash_payment(i,s,array[current_setting('payrpc.oa')::uuid,current_setting('payrpc.oa2')::uuid],current_setting('paymsg.key')::uuid,3200);
  raise exception 'Injected capture failure accepted';
 exception when check_violation then
  get stacked diagnostics err=constraint_name;
  if err is distinct from 'paymsg_force_capture_failure' then raise; end if;
 end;
end $$;
reset role;
alter table app_private.notification_events drop constraint paymsg_force_capture_failure;
do $$ begin
 if (select count(*) from public.payment_transactions)<>1 or (select count(*) from public.payment_allocations)<>1
 or exists(select 1 from public.audit_events where action='RECORD_CASH_PAYMENT')
 or exists(select 1 from app_private.notification_events) or exists(select 1 from app_private.notification_deliveries) then raise exception 'Failed capture leaked payment, audit or intent'; end if;
end $$;
set local role authenticated;
do $$
declare i uuid:=current_setting('payrpc.ia')::uuid; ib uuid:=current_setting('payrpc.ib')::uuid; s uuid:=current_setting('payrpc.sa')::uuid;
 ids uuid[]:=array[current_setting('payrpc.oa')::uuid,current_setting('payrpc.oa2')::uuid]; k uuid:=current_setting('paymsg.key')::uuid;
 p jsonb; replay jsonb;
begin
 begin perform public.record_cash_payment(i,s,ids,k,3199); raise exception 'Invalid payment accepted'; exception when invalid_parameter_value then null; end;
 -- Roll back a fully successful payment and its intent, then use same key.
 begin
  p:=public.record_cash_payment(i,s,ids,k,3200);
  if p->>'status' is distinct from 'CREATED' then raise exception 'Rollback setup failed'; end if;
  raise sqlstate 'PZ001';
 exception when sqlstate 'PZ001' then null;
 end;
 p:=public.record_cash_payment(i,s,ids,k,3200);
 if p->>'status' is distinct from 'CREATED' or jsonb_array_length(p->'allocations')<>2
 or p?'notification' or p?'destination' or p?'message_body' then raise exception 'Payment API contract changed'; end if;
 perform set_config('paymsg.new',p->'transaction'->>'id',true);
 replay:=public.record_cash_payment(i,s,array[ids[2],ids[1]],k,3200);
 if replay is distinct from (p||jsonb_build_object('status','EXISTING')) then raise exception 'Payment replay changed receipt'; end if;
 begin perform public.record_cash_payment(i,s,array[ids[1]],k,1200); raise exception 'Conflicting replay accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.record_cash_payment(ib,current_setting('payrpc.sb')::uuid,array[current_setting('payrpc.ob')::uuid],gen_random_uuid(),9000); raise exception 'Foreign payment accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('payrpc.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('payrpc.staff'),'role','authenticated','session_id',current_setting('payrpc.ss'),'is_anonymous',false)::text,true);
 p:=public.record_cash_payment(i,current_setting('payrpc.sa2')::uuid,array[current_setting('payrpc.oa3')::uuid],gen_random_uuid(),2000);
 if p->>'status' is distinct from 'CREATED' then raise exception 'Missing recipient prevented payment'; end if;
 perform set_config('paymsg.missing',p->'transaction'->>'id',true);
 perform set_config('request.jwt.claim.sub',current_setting('payrpc.ownerb'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('payrpc.ownerb'),'role','authenticated','session_id',current_setting('payrpc.bs'),'is_anonymous',false)::text,true);
 p:=public.record_cash_payment(ib,current_setting('payrpc.sb')::uuid,array[current_setting('payrpc.ob')::uuid],current_setting('paymsg.legacy_key')::uuid,9000);
 if p->>'status' is distinct from 'EXISTING' or p->'transaction'->>'id' is distinct from current_setting('paymsg.legacy') then raise exception 'Legacy replay changed receipt'; end if;
end $$;
reset role;
set constraints all immediate;
do $$
declare i uuid:=current_setting('payrpc.ia')::uuid; did uuid; q jsonb; sim jsonb; b jsonb; a jsonb;
begin
 if (select count(*) from public.payment_transactions)<>3 or (select count(*) from public.payment_allocations)<>4
 or (select sum(amount) from public.payment_transactions)<>14200 or (select sum(amount) from public.payment_allocations)<>14200
 or (select count(*) from public.audit_events where action='RECORD_CASH_PAYMENT')<>2
 or (select count(*) from app_private.notification_events)<>2 or (select count(*) from app_private.notification_deliveries)<>2
 or exists(select 1 from app_private.notification_events where source_id=current_setting('paymsg.legacy')::uuid) then raise exception 'Payment/intent counts or historical replay mismatch'; end if;
 select d.id into did from app_private.notification_events e join app_private.notification_deliveries d on d.institute_id=e.institute_id and d.event_id=e.id join public.payment_transactions t on t.id=e.payment_id
 where e.institute_id=i and e.source_id=current_setting('paymsg.new')::uuid and e.event_type='PAYMENT_CONFIRMED'
 and e.source_actor_membership_id=t.collected_by_membership_id and d.initial_status='QUEUED'
 and d.student_id=t.student_id and position(t.receipt_number in d.message_body)>0 and position('3200.00' in d.message_body)>0;
 if did is null then raise exception 'Expected receipt intent missing'; end if;
 if not exists(select 1 from app_private.notification_events e join app_private.notification_deliveries d on d.event_id=e.id and d.institute_id=e.institute_id where e.source_id=current_setting('paymsg.missing')::uuid and d.initial_status='FAILED' and d.initial_failure_code='RECIPIENT_UNAVAILABLE') then raise exception 'Missing recipient failure not visible'; end if;
 if exists(select 1 from app_private.notification_dispatch_attempts) or exists(select 1 from app_private.notification_simulation_schedules) then raise exception 'Payment caused external dispatch or schedule enablement'; end if;
 select jsonb_build_object('headers',(select jsonb_agg(to_jsonb(x) order by x.id) from public.payment_transactions x),'allocations',(select jsonb_agg(to_jsonb(x) order by x.id) from public.payment_allocations x),'audits',(select jsonb_agg(to_jsonb(x) order by x.id) from public.audit_events x)) into b;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),did);
 if q->>'status' is distinct from 'RESERVED' then raise exception 'Receipt reservation failed'; end if;
 sim:=app_private.simulate_notification_dispatch(i,(q->>'reservation_id')::uuid,'PERMANENT_REJECTION');
 if sim->>'outcome' is distinct from 'REJECTED_FINAL' or sim->'external_delivery_allowed' is distinct from 'false'::jsonb
 or not exists(select 1 from app_private.notification_delivery_state where delivery_id=did and delivery_status='FAILED') then raise exception 'Simulated failure not visible'; end if;
 select jsonb_build_object('headers',(select jsonb_agg(to_jsonb(x) order by x.id) from public.payment_transactions x),'allocations',(select jsonb_agg(to_jsonb(x) order by x.id) from public.payment_allocations x),'audits',(select jsonb_agg(to_jsonb(x) order by x.id) from public.audit_events x)) into a;
 if a is distinct from b then raise exception 'Delivery failure changed financial evidence'; end if;
 if has_function_privilege('anon','public.record_cash_payment(uuid,uuid,uuid[],uuid,numeric,text)','EXECUTE')
 or has_function_privilege('authenticated','app_private.capture_notification_event(uuid,text,uuid)','EXECUTE') then raise exception 'Privilege regression'; end if;
end $$;
select 'PAY-05.1 automatic payment confirmation assertions completed' as test_result;
rollback;
