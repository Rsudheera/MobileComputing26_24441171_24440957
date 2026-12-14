-- MSG-04.1: bounded private worker step. Simulation only; no network or scheduler.
-- One invocation processes at most one eligible delivery in one transaction.
create function app_private.run_notification_simulation_step(target_institute_id uuid,target_scenario text)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare q jsonb; simulated jsonb;
begin
 if target_institute_id is null or app_private.notification_simulator_outcome(target_scenario) is null then
  raise exception 'Invalid notification worker request' using errcode='22023',detail='INVALID_NOTIFICATION_WORKER_REQUEST';
 end if;
 -- Never wait behind another worker or business writer holding this tenant lock.
 -- Existing queue/dispatch interfaces acquire the same lock again in this transaction.
 begin
  perform 1 from public.institutes i where i.id=target_institute_id and i.status='ACTIVE' for update nowait;
  if not found then
   return jsonb_build_object('status','NO_ACTIVE_INSTITUTE','processed',false,'dispatch_mode','SIMULATION','external_delivery_allowed',false);
  end if;
 exception when lock_not_available then
  return jsonb_build_object('status','BUSY','processed',false,'dispatch_mode','SIMULATION','external_delivery_allowed',false);
 end;
 q:=app_private.reserve_notification_delivery(target_institute_id,gen_random_uuid(),null);
 if q->>'status'='NO_WORK' then
  return jsonb_build_object('status','NO_WORK','processed',false,'dispatch_mode','SIMULATION','external_delivery_allowed',false);
 elsif q->>'status'='BLOCKED' then
  return jsonb_build_object('status','BLOCKED','processed',true,'delivery_id',q->>'delivery_id',
   'failure_code',q->>'failure_code','dispatch_mode','SIMULATION','external_delivery_allowed',false);
 elsif q->>'status' is distinct from 'RESERVED' or q->'usable' is distinct from 'true'::jsonb then
  -- Unexpected reservation state must not commit a partially processed step.
  raise exception 'Worker reservation unavailable' using errcode='55000',detail='NOTIFICATION_WORKER_RESERVATION_STATE';
 end if;
 simulated:=app_private.simulate_notification_dispatch(target_institute_id,(q->>'reservation_id')::uuid,target_scenario);
 if simulated->>'status' is distinct from 'SIMULATED' or simulated->'created' is distinct from 'true'::jsonb then
  -- Roll back the fresh reservation if the durable dispatch boundary did not complete.
  raise exception 'Worker simulation unavailable' using errcode='55000',detail='NOTIFICATION_WORKER_DISPATCH_STATE';
 end if;
 return jsonb_build_object('status','SIMULATED','processed',true,'delivery_id',q->>'delivery_id',
  'attempt_id',simulated->>'attempt_id','attempt_number',simulated->'attempt_number',
  'scenario',simulated->>'scenario','outcome',simulated->>'outcome',
  'failure_code',simulated->'failure_code','retry_at',simulated->'retry_at',
  'dispatch_mode','SIMULATION','external_delivery_allowed',false);
end $$;
revoke all on function app_private.run_notification_simulation_step(uuid,text) from public,anon,authenticated;
