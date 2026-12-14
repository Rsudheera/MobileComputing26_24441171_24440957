-- MSG-03.1 extension of existing rollback-only MSG-02.1 fixture.
-- No provider operation, no real sends. No hosted execution.
do $$
declare ia uuid:=current_setting('attclose.ia')::uuid; ib uuid:=current_setting('attclose.ib')::uuid;
 paid uuid; present_id uuid; absent_id uuid; cancel_id uuid; move_id uuid; q jsonb; replay jsonb; rel jsonb; detail jsonb;
 rid uuid:=gen_random_uuid(); release_id uuid; old_id uuid; k uuid:=gen_random_uuid(); original_deliveries jsonb; original_events jsonb;
begin
 if current_database()<>'cls02_ci' or (select count(*) from app_private.notification_events)<>9 then raise exception 'Queue CI fixture missing'; end if;
 select d.id into paid from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.institute_id=ia and e.event_type='PAYMENT_CONFIRMED' and d.initial_status='QUEUED';
 select d.id into present_id from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.institute_id=ia and e.event_type='ATTENDANCE_PRESENT' and d.initial_status='QUEUED';
 select d.id into absent_id from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.institute_id=ia and e.event_type='ATTENDANCE_ABSENT' and d.initial_status='QUEUED';
 select d.id into cancel_id from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.institute_id=ia and e.event_type='SESSION_CANCELLED' and d.initial_status='QUEUED';
 select d.id into move_id from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.institute_id=ia and e.event_type='SESSION_RESCHEDULED' and d.initial_status='QUEUED';
 if num_nonnulls(paid,present_id,absent_id,cancel_id,move_id)<>5 then raise exception 'Expected queued intents missing'; end if;
 perform set_config('msgq.ia',ia::text,true); perform set_config('msgq.present',present_id::text,true);
 perform set_config('msgq.absent',absent_id::text,true); perform set_config('msgq.paid',paid::text,true);
 perform set_config('msgq.audits',(select count(*)::text from public.audit_events),true);
 perform set_config('msgq.events',(select jsonb_agg(to_jsonb(e) order by e.id)::text from app_private.notification_events e),true);
 perform set_config('msgq.deliveries',(select jsonb_agg(to_jsonb(d) order by d.id)::text from app_private.notification_deliveries d),true);
 -- The previous test revoked this exact selected payment contact after capture.
 q:=app_private.reserve_notification_delivery(ia,rid,paid);
 if q->>'status'<>'BLOCKED' or q->>'failure_code'<>'RECIPIENT_CHANGED' or q->'usable' is distinct from 'false'::jsonb or q->'created' is distinct from 'true'::jsonb then raise exception 'Revoked recipient was not blocked'; end if;
 replay:=app_private.reserve_notification_delivery(ia,rid,paid);
 if replay is distinct from (q||jsonb_build_object('created',false)) then raise exception 'Blocked replay mismatch'; end if;
 q:=app_private.reserve_notification_delivery(ia,gen_random_uuid(),paid);
 if q->>'status'<>'NO_WORK' then raise exception 'Blocked delivery reclaimed'; end if;
 q:=app_private.reserve_notification_delivery(ib,gen_random_uuid(),present_id);
 if q->>'status'<>'NO_WORK' then raise exception 'Cross tenant target reserved'; end if;
 q:=app_private.reserve_notification_delivery(ia,k,present_id);
 old_id:=(q->>'reservation_id')::uuid;
 if q->>'status'<>'RESERVED' or q->'created' is distinct from 'true'::jsonb or q->'usable' is distinct from 'true'::jsonb
 or q->>'delivery_activation'<>'NOT_CONFIGURED' or q?'destination' or q?'message_body' or old_id is null
 or (q->>'lease_until')::timestamptz<=clock_timestamp() then raise exception 'Reservation mismatch'; end if;
 replay:=app_private.reserve_notification_delivery(ia,k,present_id);
 if replay is distinct from (q||jsonb_build_object('created',false)) then raise exception 'Reservation replay mismatch'; end if;
 begin perform app_private.reserve_notification_delivery(ia,k,absent_id); raise exception 'Conflicting request accepted'; exception when invalid_parameter_value then null; end;
 q:=app_private.reserve_notification_delivery(ia,gen_random_uuid(),present_id);
 if q->>'status'<>'NO_WORK' then raise exception 'Active reservation duplicated'; end if;
 q:=app_private.release_notification_reservation(ib,old_id);
 if q->>'status'<>'RESERVATION_NOT_FOUND' then raise exception 'Cross tenant release allowed'; end if;
 rel:=app_private.release_notification_reservation(ia,old_id);
 if rel->>'status'<>'RELEASED' or rel->'created' is distinct from 'true'::jsonb then raise exception 'Release failed'; end if;
 replay:=app_private.release_notification_reservation(ia,old_id);
 if replay is distinct from (rel||jsonb_build_object('created',false)) then raise exception 'Release replay mismatch'; end if;
 replay:=app_private.reserve_notification_delivery(ia,k,present_id);
 if replay->'usable' is distinct from 'false'::jsonb or replay->>'reservation_id'<>old_id::text then raise exception 'Old reservation resurrected'; end if;
 q:=app_private.reserve_notification_delivery(ia,gen_random_uuid(),present_id);
 if q->>'status'<>'RESERVED' or q->>'reservation_id'=old_id::text then raise exception 'Released work not reclaimed'; end if;
 rel:=app_private.release_notification_reservation(ia,(q->>'reservation_id')::uuid);
 if rel->>'status'<>'RELEASED' then raise exception 'Second release failed'; end if;
 -- Disabled attendance preference blocks a queued intent before dispatch.
 update public.institutes set notification_preferences=jsonb_set(notification_preferences,'{sms_v1,attendance_present_enabled}','false') where id=ia;
 q:=app_private.reserve_notification_delivery(ia,gen_random_uuid(),present_id);
 if q->>'status'<>'BLOCKED' or q->>'failure_code'<>'PREFERENCE_CHANGED' then raise exception 'Disabled preference not blocked'; end if;
 -- The fixture has a newer cancellation history row and no live replacement.
 q:=app_private.reserve_notification_delivery(ia,gen_random_uuid(),cancel_id);
 if q->>'status'<>'BLOCKED' or q->>'failure_code'<>'SOURCE_CHANGED' then raise exception 'Superseded cancellation accepted'; end if;
 q:=app_private.reserve_notification_delivery(ia,gen_random_uuid(),move_id);
 if q->>'status'<>'BLOCKED' or q->>'failure_code'<>'SOURCE_CHANGED' then raise exception 'Missing successor accepted'; end if;
end $$;
-- Test-only past reservation: disable only the insert guard in the disposable
-- fixture; preserve constraints, then re-enable before exercising the API.
alter table app_private.notification_queue_events disable trigger guard_notification_queue_insert;
insert into app_private.notification_queue_events(institute_id,delivery_id,version,action,request_id,requested_delivery_id,recorded_at,lease_until)
values(current_setting('msgq.ia')::uuid,current_setting('msgq.absent')::uuid,1,'RESERVED',gen_random_uuid(),current_setting('msgq.absent')::uuid,clock_timestamp()-interval '3 minutes',clock_timestamp()-interval '1 minute');
alter table app_private.notification_queue_events enable trigger guard_notification_queue_insert;
do $$
declare ia uuid:=current_setting('msgq.ia')::uuid; did uuid:=current_setting('msgq.absent')::uuid; expired uuid; q jsonb; r jsonb; fresh uuid;
begin
 select id into expired from app_private.notification_queue_events where institute_id=ia and delivery_id=did and version=1;
 q:=app_private.reserve_notification_delivery(ia,gen_random_uuid());
 fresh:=(q->>'reservation_id')::uuid;
 if q->>'status'<>'RESERVED' or q->>'delivery_id'<>did::text or fresh=expired or q->'usable' is distinct from 'true'::jsonb then raise exception 'Expired reservation not safely recovered'; end if;
 r:=app_private.release_notification_reservation(ia,expired);
 if r->>'status'<>'STALE_RESERVATION' then raise exception 'Expired reservation released'; end if;
 r:=app_private.reserve_notification_delivery(ia,gen_random_uuid());
 if r->>'status'<>'NO_WORK' then raise exception 'Reserved work selected again'; end if;
 r:=app_private.release_notification_reservation(ia,fresh);
 if r->>'status'<>'RELEASED' then raise exception 'Recovered reservation not released'; end if;
 if (select count(*) from app_private.notification_queue_events)<>11 then raise exception 'Queue transition count mismatch'; end if;
 if exists(select 1 from app_private.notification_delivery_state where attempt_count<>0 or provider_reference is not null or delivery_status in ('SENT','DELIVERED')) then raise exception 'Reservation falsely counted as provider attempt'; end if;
 begin update app_private.notification_queue_events set version=99; raise exception 'Queue event mutable'; exception when object_not_in_prerequisite_state then null; end;
 begin delete from app_private.notification_queue_events; raise exception 'Queue event deletable'; exception when object_not_in_prerequisite_state then null; end;
 begin truncate app_private.notification_queue_events; raise exception 'Queue event truncatable'; exception when object_not_in_prerequisite_state then null; end;
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('msgq.ia')::uuid; q jsonb; d uuid:=current_setting('msgq.paid')::uuid;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 q:=public.get_notification_details(ia,d);
 if q->>'delivery_status'<>'FAILED' or q->>'initial_status'<>'QUEUED' or q->>'failure_code'<>'RECIPIENT_CHANGED' or q->>'attempt_count'<>'0' then raise exception 'Effective history projection mismatch'; end if;
 begin perform app_private.reserve_notification_delivery(ia,gen_random_uuid()); raise exception 'Client reserved queue'; exception when insufficient_privilege then null; end;
 begin perform app_private.release_notification_reservation(ia,gen_random_uuid()); raise exception 'Client released queue'; exception when insufficient_privilege then null; end;
 begin perform 1 from app_private.notification_queue_events; raise exception 'Client queue read allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if (select jsonb_agg(to_jsonb(e) order by e.id) from app_private.notification_events e) is distinct from current_setting('msgq.events')::jsonb
 or (select jsonb_agg(to_jsonb(d) order by d.id) from app_private.notification_deliveries d) is distinct from current_setting('msgq.deliveries')::jsonb
 or (select count(*)::text from public.audit_events)<>current_setting('msgq.audits') then raise exception 'Queue mutated original evidence or audit'; end if;
 if has_function_privilege('anon','app_private.reserve_notification_delivery(uuid,uuid,uuid)','EXECUTE')
 or has_function_privilege('authenticated','app_private.reserve_notification_delivery(uuid,uuid,uuid)','EXECUTE')
 or has_function_privilege('authenticated','app_private.release_notification_reservation(uuid,uuid)','EXECUTE')
 or has_table_privilege('authenticated','app_private.notification_queue_events','SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
 or not (select relrowsecurity from pg_class where oid='app_private.notification_queue_events'::regclass) then raise exception 'Queue grants mismatch'; end if;
end $$;
select 'MSG-03.1 pre-dispatch queue assertions completed' as test_result;
rollback;
