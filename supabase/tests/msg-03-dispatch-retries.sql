-- Run only after the MSG-02.1 rollback fixture in the same transaction.
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; other_i uuid:=current_setting('attclose.ib')::uuid;
 did uuid; other_d uuid; q jsonb; a jsonb; o jsonb; replay jsonb; rid uuid; aid uuid;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 select d.id into did from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.institute_id=i and e.event_type='ATTENDANCE_PRESENT' and d.initial_status='QUEUED';
 select d.id into other_d from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.institute_id=i and e.event_type='ATTENDANCE_ABSENT' and d.initial_status='QUEUED';
 if did is null or other_d is null then raise exception 'Dispatch fixture missing'; end if;
 perform set_config('msgd.i',i::text,true); perform set_config('msgd.did',did::text,true); perform set_config('msgd.other',other_d::text,true);
 perform set_config('msgd.audit',(select count(*)::text from public.audit_events),true);
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),did); rid:=(q->>'reservation_id')::uuid;
 if q->>'status'<>'RESERVED' then raise exception 'Reservation failed'; end if;
 a:=app_private.begin_notification_dispatch(other_i,rid);
 if a->>'status'<>'RESERVATION_NOT_FOUND' then raise exception 'Foreign begin accepted'; end if;
 a:=app_private.begin_notification_dispatch(i,rid); aid:=(a->>'attempt_id')::uuid;
 if a->>'status'<>'STARTED' or a->>'attempt_number'<>'1' or a->'may_simulate' is distinct from 'true'::jsonb or a->'external_delivery_allowed' is distinct from 'false'::jsonb or a?'destination' or a?'message_body' then raise exception 'Start boundary mismatch'; end if;
 replay:=app_private.begin_notification_dispatch(i,rid);
 if replay->>'status'<>'EXISTING' or replay->>'attempt_id'<>aid::text or replay->'may_simulate' is distinct from 'false'::jsonb then raise exception 'Duplicate dispatch authorized'; end if;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),did);
 if q->>'status'<>'NO_WORK' then raise exception 'In-flight work reclaimed'; end if;
 q:=app_private.release_notification_reservation(i,rid);
 if q->>'status'<>'DISPATCH_STARTED' then raise exception 'Started reservation released'; end if;
 o:=app_private.record_notification_simulation_outcome(other_i,aid,'ACCEPTED');
 if o->>'status'<>'ATTEMPT_NOT_FOUND' then raise exception 'Foreign outcome accepted'; end if;
 o:=app_private.record_notification_simulation_outcome(i,aid,'REJECTED_RETRYABLE');
 if o->>'status'<>'RECORDED' or o->>'failure_code'<>'PROVIDER_REJECTED_TEMPORARY' or (o->>'retry_at')::timestamptz<=clock_timestamp() then raise exception 'Backoff missing'; end if;
 replay:=app_private.record_notification_simulation_outcome(i,aid,'REJECTED_RETRYABLE');
 if replay is distinct from (o||jsonb_build_object('created',false)) then raise exception 'Outcome replay mismatch'; end if;
 begin perform app_private.record_notification_simulation_outcome(i,aid,'ACCEPTED'); raise exception 'Conflicting outcome accepted'; exception when invalid_parameter_value then null; end;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),did);
 if q->>'status'<>'NO_WORK' then raise exception 'Retry before due'; end if;
end $$;
-- Test-only time travel, confined to rolled-back fixtures. Preserve relative
-- timestamps and constraints; immediately restore immutability triggers.
alter table app_private.notification_queue_events disable trigger reject_notification_queue_change;
alter table app_private.notification_dispatch_attempts disable trigger reject_notification_attempt_change;
alter table app_private.notification_dispatch_outcomes disable trigger reject_notification_outcome_change;
update app_private.notification_queue_events set recorded_at=recorded_at-interval '10 minutes',lease_until=lease_until-interval '10 minutes' where delivery_id=current_setting('msgd.did')::uuid;
update app_private.notification_dispatch_attempts set started_at=started_at-interval '10 minutes',outcome_deadline=outcome_deadline-interval '10 minutes' where delivery_id=current_setting('msgd.did')::uuid;
update app_private.notification_dispatch_outcomes set recorded_at=recorded_at-interval '10 minutes',retry_at=retry_at-interval '10 minutes' where attempt_id in (select id from app_private.notification_dispatch_attempts where delivery_id=current_setting('msgd.did')::uuid);
alter table app_private.notification_queue_events enable trigger reject_notification_queue_change;
alter table app_private.notification_dispatch_attempts enable trigger reject_notification_attempt_change;
alter table app_private.notification_dispatch_outcomes enable trigger reject_notification_outcome_change;
do $$
declare i uuid:=current_setting('msgd.i')::uuid; did uuid:=current_setting('msgd.did')::uuid; q jsonb; a jsonb; o jsonb;
begin
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),did);
 if q->>'status'<>'RESERVED' then raise exception 'Due retry not reserved'; end if;
 a:=app_private.begin_notification_dispatch(i,(q->>'reservation_id')::uuid);
 if a->>'status'<>'STARTED' or a->>'attempt_number'<>'2' then raise exception 'Second attempt missing'; end if;
 o:=app_private.record_notification_simulation_outcome(i,(a->>'attempt_id')::uuid,'REJECTED_RETRYABLE');
 if (o->>'retry_at')::timestamptz<clock_timestamp()+interval '4 minutes' then raise exception 'Second backoff mismatch'; end if;
end $$;
alter table app_private.notification_queue_events disable trigger reject_notification_queue_change;
alter table app_private.notification_dispatch_attempts disable trigger reject_notification_attempt_change;
alter table app_private.notification_dispatch_outcomes disable trigger reject_notification_outcome_change;
update app_private.notification_queue_events set recorded_at=recorded_at-interval '10 minutes',lease_until=lease_until-interval '10 minutes' where delivery_id=current_setting('msgd.did')::uuid;
update app_private.notification_dispatch_attempts set started_at=started_at-interval '10 minutes',outcome_deadline=outcome_deadline-interval '10 minutes' where delivery_id=current_setting('msgd.did')::uuid;
update app_private.notification_dispatch_outcomes set recorded_at=recorded_at-interval '10 minutes',retry_at=retry_at-interval '10 minutes' where attempt_id in (select id from app_private.notification_dispatch_attempts where delivery_id=current_setting('msgd.did')::uuid);
alter table app_private.notification_queue_events enable trigger reject_notification_queue_change;
alter table app_private.notification_dispatch_attempts enable trigger reject_notification_attempt_change;
alter table app_private.notification_dispatch_outcomes enable trigger reject_notification_outcome_change;
do $$
declare i uuid:=current_setting('msgd.i')::uuid; did uuid:=current_setting('msgd.did')::uuid; other_d uuid:=current_setting('msgd.other')::uuid; q jsonb; a jsonb; o jsonb;
begin
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),did);
 a:=app_private.begin_notification_dispatch(i,(q->>'reservation_id')::uuid);
 if a->>'status'<>'STARTED' or a->>'attempt_number'<>'3' then raise exception 'Third attempt missing'; end if;
 o:=app_private.record_notification_simulation_outcome(i,(a->>'attempt_id')::uuid,'REJECTED_RETRYABLE');
 if o->'retry_at' is distinct from 'null'::jsonb then raise exception 'Retry limit not enforced'; end if;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),did);
 if q->>'status'<>'NO_WORK' then raise exception 'Fourth attempt eligible'; end if;
 if not exists(select 1 from app_private.notification_delivery_state where delivery_id=did and delivery_status='FAILED' and failure_code='RETRY_LIMIT_REACHED' and attempt_count=3) then raise exception 'Exhausted projection mismatch'; end if;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),other_d);
 a:=app_private.begin_notification_dispatch(i,(q->>'reservation_id')::uuid);
 if a->>'status'<>'STARTED' then raise exception 'Unknown-outcome fixture start failed'; end if;
 perform set_config('msgd.unknown',a->>'attempt_id',true);
end $$;
alter table app_private.notification_queue_events disable trigger reject_notification_queue_change;
alter table app_private.notification_dispatch_attempts disable trigger reject_notification_attempt_change;
update app_private.notification_queue_events set recorded_at=recorded_at-interval '10 minutes',lease_until=lease_until-interval '10 minutes' where delivery_id=current_setting('msgd.other')::uuid;
update app_private.notification_dispatch_attempts set started_at=started_at-interval '10 minutes',outcome_deadline=outcome_deadline-interval '10 minutes' where id=current_setting('msgd.unknown')::uuid;
alter table app_private.notification_queue_events enable trigger reject_notification_queue_change;
alter table app_private.notification_dispatch_attempts enable trigger reject_notification_attempt_change;
do $$
declare i uuid:=current_setting('msgd.i')::uuid; did uuid:=current_setting('msgd.other')::uuid; aid uuid:=current_setting('msgd.unknown')::uuid; q jsonb; o jsonb;
begin
 if not exists(select 1 from app_private.notification_delivery_state where delivery_id=did and delivery_status='FAILED' and failure_code='OUTCOME_UNCERTAIN' and attempt_count=1) then raise exception 'Unresolved deadline projection mismatch'; end if;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),did);
 if q->>'status'<>'NO_WORK' then raise exception 'Unresolved dispatch reclaimed after expiry'; end if;
 o:=app_private.record_notification_simulation_outcome(i,aid,'UNKNOWN');
 if o->>'failure_code'<>'OUTCOME_UNCERTAIN' or o->'retry_at' is distinct from 'null'::jsonb then raise exception 'Unknown outcome incorrectly retryable'; end if;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),did);
 if q->>'status'<>'NO_WORK' then raise exception 'Unknown dispatch reclaimed'; end if;
 begin update app_private.notification_dispatch_attempts set attempt_number=1; raise exception 'Attempt mutable'; exception when object_not_in_prerequisite_state then null; end;
 begin delete from app_private.notification_dispatch_outcomes; raise exception 'Outcome deletable'; exception when object_not_in_prerequisite_state then null; end;
end $$;
set local role authenticated;
do $$ declare d jsonb; i uuid:=current_setting('msgd.i')::uuid; begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 d:=public.get_notification_details(i,current_setting('msgd.did')::uuid);
 if d->>'delivery_status'<>'FAILED' or d->>'attempt_count'<>'3' or d->>'failure_code'<>'RETRY_LIMIT_REACHED' or d->>'initial_status'<>'QUEUED' then raise exception 'History retry projection mismatch'; end if;
 begin perform app_private.begin_notification_dispatch(i,gen_random_uuid()); raise exception 'Client dispatch allowed'; exception when insufficient_privilege then null; end;
 begin perform app_private.record_notification_simulation_outcome(i,gen_random_uuid(),'ACCEPTED'); raise exception 'Client outcome allowed'; exception when insufficient_privilege then null; end;
 begin perform 1 from app_private.notification_dispatch_attempts; raise exception 'Client attempt read allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if (select count(*) from app_private.notification_dispatch_attempts)<>4 or (select count(*) from app_private.notification_dispatch_outcomes)<>4
 or (select count(*) from app_private.notification_events)<>9 or (select count(*)::text from public.audit_events)<>current_setting('msgd.audit')
 or exists(select 1 from app_private.notification_dispatch_outcomes where provider_reference is not null)
 or has_function_privilege('anon','app_private.begin_notification_dispatch(uuid,uuid)','EXECUTE')
 or has_table_privilege('authenticated','app_private.notification_dispatch_outcomes','SELECT,INSERT,UPDATE,DELETE,TRUNCATE') then raise exception 'Dispatch reconciliation mismatch'; end if;
end $$;
select 'MSG-03.2 dispatch retry assertions completed' as test_result;
rollback;
