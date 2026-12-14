-- Run after original ATT-05.1 closure/correction assertions, in same rollback.
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; aid uuid:=current_setting('attclose.absent_paid')::uuid;
 did uuid; p jsonb; req uuid:=gen_random_uuid(); original jsonb; row_count_before bigint;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 select d.id,to_jsonb(d) into strict did,original
 from app_private.notification_deliveries d join app_private.notification_events e on e.institute_id=d.institute_id and e.id=d.event_id
 where e.institute_id=i and e.attendance_id=aid and e.event_type='ATTENDANCE_ABSENT' and d.initial_status='QUEUED';
 if app_private.notification_reservation_failure(i,did) is distinct from 'SOURCE_CHANGED' then raise exception 'Corrected absence not fenced'; end if;
 select count(*) into row_count_before from app_private.notification_events;
 p:=app_private.reserve_notification_delivery(i,req,did);
 if p->>'status' is distinct from 'BLOCKED' or p->>'failure_code' is distinct from 'SOURCE_CHANGED' or p->'usable' is distinct from 'false'::jsonb then raise exception 'Corrected absence reservation not blocked'; end if;
 if app_private.reserve_notification_delivery(i,req,did) is distinct from (p||jsonb_build_object('created',false)) then raise exception 'Reservation replay changed evidence'; end if;
 if (select count(*) from app_private.notification_queue_events where institute_id=i and delivery_id=did and action='BLOCKED')<>1
 or exists(select 1 from app_private.notification_dispatch_attempts)
 or (select to_jsonb(d) from app_private.notification_deliveries d where id=did) is distinct from original
 or (select count(*) from app_private.notification_events)<>row_count_before then raise exception 'Correction/replay changed original delivery or created attempt'; end if;
end $$;
select 'ATT-05.3 correction and duplicate reservation fencing passed' as test_result;
rollback;
