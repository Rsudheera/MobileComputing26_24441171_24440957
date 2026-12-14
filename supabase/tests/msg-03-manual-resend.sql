-- MSG-03.3: extend MSG-02.1 and MSG-03.2 rollback fixtures.
do $$
declare i uuid:=current_setting('msgd.i')::uuid; did uuid:=current_setting('msgd.did')::uuid; a uuid; unknown_a uuid:=current_setting('msgd.unknown')::uuid;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 select id into a from app_private.notification_dispatch_attempts where institute_id=i and delivery_id=did and attempt_number=3;
 if a is null then raise exception 'Exhausted attempt fixture missing'; end if;
 perform set_config('msgr.attempt',a::text,true);
 perform set_config('msgr.req',gen_random_uuid()::text,true);
 perform set_config('msgr.events',(select jsonb_agg(to_jsonb(x) order by x.id)::text from app_private.notification_events x),true);
 perform set_config('msgr.deliveries',(select jsonb_agg(to_jsonb(x) order by x.id)::text from app_private.notification_deliveries x),true);
 perform set_config('msgr.attempts',(select jsonb_agg(to_jsonb(x) order by x.id)::text from app_private.notification_dispatch_attempts x),true);
 perform set_config('msgr.outcomes',(select jsonb_agg(to_jsonb(x) order by x.attempt_id)::text from app_private.notification_dispatch_outcomes x),true);
end $$;
set local role authenticated;
do $$
declare i uuid:=current_setting('msgd.i')::uuid; did uuid:=current_setting('msgd.did')::uuid; aid uuid:=current_setting('msgr.attempt')::uuid; q jsonb;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 q:=public.get_notification_details(i,did);
 if q->'can_request_resend' is distinct from 'true'::jsonb or q->>'latest_attempt_id'<>aid::text or q->>'delivery_status'<>'FAILED' then raise exception 'Resend detail eligibility mismatch'; end if;
 q:=public.request_notification_resend(i,current_setting('msgd.other')::uuid,current_setting('msgd.unknown')::uuid,gen_random_uuid(),'Confirmed test failure');
 if q->>'status'<>'OUTCOME_UNCERTAIN' then raise exception 'Uncertain resend accepted'; end if;
 q:=public.request_notification_resend(i,did,gen_random_uuid(),gen_random_uuid(),'Confirmed test failure');
 if q->>'status'<>'ATTEMPT_CHANGED' then raise exception 'Stale attempt accepted'; end if;
 q:=public.request_notification_resend(i,gen_random_uuid(),aid,gen_random_uuid(),'Confirmed test failure');
 if q->>'status'<>'NOTIFICATION_NOT_FOUND' then raise exception 'Unknown delivery accepted'; end if;
 begin perform public.request_notification_resend(i,did,aid,gen_random_uuid(),' '); raise exception 'Blank reason accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.request_notification_resend(current_setting('attclose.ib')::uuid,did,aid,gen_random_uuid(),'Confirmed test failure'); raise exception 'Cross tenant request accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('attclose.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attclose.staff'),'role','authenticated','session_id',current_setting('attclose.ss'),'is_anonymous',false)::text,true);
 begin perform public.request_notification_resend(i,did,aid,gen_random_uuid(),'Confirmed test failure'); raise exception 'Unauthorized staff request accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
end $$;
reset role;
-- Ensure audit failure rolls back the authorization rather than leaving work eligible.
alter table public.audit_events add constraint msgr_force_failure check(action<>'REQUEST_NOTIFICATION_RESEND') not valid;
set local role authenticated;
do $$ declare d text; begin
 begin perform public.request_notification_resend(current_setting('msgd.i')::uuid,current_setting('msgd.did')::uuid,current_setting('msgr.attempt')::uuid,current_setting('msgr.req')::uuid,'Confirmed test failure'); raise exception 'Audit failure accepted';
 exception when check_violation then get stacked diagnostics d=constraint_name; if d is distinct from 'msgr_force_failure' then raise; end if; end;
end $$;
reset role;
alter table public.audit_events drop constraint msgr_force_failure;
do $$ begin
 if exists(select 1 from app_private.notification_manual_resends) then raise exception 'Failed audit leaked authorization'; end if;
end $$;
-- Test revalidation without committing a preference change.
do $$ declare i uuid:=current_setting('msgd.i')::uuid; did uuid:=current_setting('msgd.did')::uuid; aid uuid:=current_setting('msgr.attempt')::uuid;
begin
 begin
 update public.institutes set notification_preferences=jsonb_set(notification_preferences,'{sms_v1,attendance_present_enabled}','false') where id=i;
 if app_private.notification_manual_resend_failure(i,did,aid) is distinct from 'PREFERENCE_CHANGED' then raise exception 'Disabled preference accepted'; end if;
 raise sqlstate 'P0002';
 exception when no_data_found then null; end;
end $$;
-- Authorized delegated staff may queue; use owner for exact replay tests.
set local role authenticated;
do $$
declare i uuid:=current_setting('msgd.i')::uuid; did uuid:=current_setting('msgd.did')::uuid; aid uuid:=current_setting('msgr.attempt')::uuid; req uuid:=current_setting('msgr.req')::uuid; q jsonb; first jsonb;
begin
 first:=public.request_notification_resend(i,did,aid,req,'  Confirmed test failure  ');
 if first->>'status'<>'RESEND_QUEUED' or first->'created' is distinct from 'true'::jsonb or first->'external_delivery_allowed' is distinct from 'false'::jsonb or first?'destination' or first?'request_id' then raise exception 'Resend authorization mismatch'; end if;
 perform set_config('msgr.id',first->>'resend_id',true);
 q:=public.request_notification_resend(i,did,aid,req,'Confirmed test failure');
 if q is distinct from (first||jsonb_build_object('status','EXISTING','created',false)) then raise exception 'Resend replay mismatch'; end if;
 begin perform public.request_notification_resend(i,did,aid,req,'Different reason'); raise exception 'Conflicting replay accepted'; exception when invalid_parameter_value then null; end;
 q:=public.request_notification_resend(i,did,aid,gen_random_uuid(),'Confirmed test failure');
 if q->>'status'<>'MANUAL_RESEND_LIMIT_REACHED' then raise exception 'Second manual authorization accepted'; end if;
 q:=public.get_notification_details(i,did);
 if q->>'delivery_status'<>'QUEUED' or q->>'attempt_count'<>'3' or q->>'manual_resend_id'<>first->>'resend_id' or q->'can_request_resend' is distinct from 'false'::jsonb then raise exception 'Manual queued projection mismatch'; end if;
 begin perform 1 from app_private.notification_manual_resends; raise exception 'Direct manual resend read'; exception when insufficient_privilege then null; end;
end $$;
reset role;
-- Allow old reservation to expire, only within the rollback fixture.
alter table app_private.notification_queue_events disable trigger reject_notification_queue_change;
update app_private.notification_queue_events set recorded_at=recorded_at-interval '10 minutes',lease_until=lease_until-interval '10 minutes' where delivery_id=current_setting('msgd.did')::uuid and action='RESERVED';
alter table app_private.notification_queue_events enable trigger reject_notification_queue_change;
do $$
declare i uuid:=current_setting('msgd.i')::uuid; did uuid:=current_setting('msgd.did')::uuid; q jsonb; a jsonb; o jsonb; rid uuid;
begin
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),did);
 if q->>'status'<>'RESERVED' then raise exception 'Manual work not reserved'; end if;
 rid:=(q->>'reservation_id')::uuid;
 a:=app_private.begin_notification_dispatch(i,rid);
 if a->>'status'<>'STARTED' or a->>'attempt_number'<>'4' or a->'external_delivery_allowed' is distinct from 'false'::jsonb then raise exception 'Fourth manual attempt missing'; end if;
 q:=app_private.begin_notification_dispatch(i,rid);
 if q->>'status'<>'EXISTING' or q->'may_simulate' is distinct from 'false'::jsonb then raise exception 'Manual duplicate start permitted'; end if;
 o:=app_private.record_notification_simulation_outcome(i,(a->>'attempt_id')::uuid,'REJECTED_RETRYABLE');
 if o->'retry_at' is distinct from 'null'::jsonb then raise exception 'Manual attempt reset automatic budget'; end if;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),did);
 if q->>'status'<>'NO_WORK' then raise exception 'Fifth attempt eligible'; end if;
 if not exists(select 1 from app_private.notification_delivery_state where delivery_id=did and delivery_status='FAILED' and attempt_count=4 and failure_code='RETRY_LIMIT_REACHED') then raise exception 'Manual final projection mismatch'; end if;
 if (select count(*) from app_private.notification_manual_resends)<>1 or (select count(*) from app_private.notification_dispatch_attempts)<>5 or (select count(*) from app_private.notification_dispatch_outcomes)<>5
 or (select jsonb_agg(to_jsonb(x) order by x.id) from app_private.notification_events x) is distinct from current_setting('msgr.events')::jsonb
 or (select jsonb_agg(to_jsonb(x) order by x.id) from app_private.notification_deliveries x) is distinct from current_setting('msgr.deliveries')::jsonb
 or (select jsonb_agg(to_jsonb(x) order by x.id) from app_private.notification_dispatch_attempts x where x.attempt_number<>4) is distinct from current_setting('msgr.attempts')::jsonb
 or (select jsonb_agg(to_jsonb(x) order by x.attempt_id) from app_private.notification_dispatch_outcomes x join app_private.notification_dispatch_attempts a on a.id=x.attempt_id where a.attempt_number<>4) is distinct from current_setting('msgr.outcomes')::jsonb
 or (select count(*) from public.audit_events)<>current_setting('msgd.audit')::integer+1
 or (select count(*) from public.audit_events where action='REQUEST_NOTIFICATION_RESEND' and entity_id=did and reason='Confirmed test failure' and after_data->>'resend_id'=current_setting('msgr.id'))<>1 then raise exception 'Manual resend evidence reconciliation mismatch'; end if;
 begin update app_private.notification_manual_resends set reason='Silent change'; raise exception 'Manual authorization mutable'; exception when object_not_in_prerequisite_state then null; end;
 begin delete from app_private.notification_manual_resends; raise exception 'Manual authorization deletable'; exception when object_not_in_prerequisite_state then null; end;
 if has_function_privilege('anon','public.request_notification_resend(uuid,uuid,uuid,uuid,text)','EXECUTE')
 or not has_function_privilege('authenticated','public.request_notification_resend(uuid,uuid,uuid,uuid,text)','EXECUTE')
 or has_table_privilege('authenticated','app_private.notification_manual_resends','SELECT,INSERT,UPDATE,DELETE,TRUNCATE') then raise exception 'Manual resend grants mismatch'; end if;
end $$;
select 'MSG-03.3 manual resend assertions completed' as test_result;
rollback;
