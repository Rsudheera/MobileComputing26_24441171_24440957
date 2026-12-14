-- Append to the existing ATT-03 manual attendance rollback fixture.
-- The preference default is disabled. All QR/manual duplicates, invalid
-- requests and revoked permission cases in the original fixture still run.
do $$
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 if (select count(*) from app_private.notification_events where event_type='ATTENDANCE_PRESENT')<>2
 or (select count(*) from app_private.notification_events where event_type='ATTENDANCE_ABSENT')<>0
 or (select count(*) from app_private.notification_events where event_type='PAYMENT_CONFIRMED')<>2 then raise exception 'Unexpected producer event counts'; end if;
 if exists(select 1 from app_private.attendance_records a where (select count(*) from app_private.notification_events e join app_private.notification_deliveries d on d.institute_id=e.institute_id and d.event_id=e.id where e.institute_id=a.institute_id and e.event_type='ATTENDANCE_PRESENT' and e.source_id=a.id and e.attendance_id=a.id and e.source_actor_membership_id=a.recorded_by_membership_id and e.occurred_at=a.recorded_at and d.student_id=a.student_id and not e.notification_enabled and d.initial_status='SUPPRESSED' and d.initial_failure_code='PREFERENCE_DISABLED' and d.recipient_id is null and d.destination is null and d.message_body is null)<>1) then raise exception 'Default-disabled capture or deduplication mismatch'; end if;
 if exists(select 1 from app_private.notification_dispatch_attempts) or exists(select 1 from app_private.notification_simulation_schedules) then raise exception 'Producer started dispatch'; end if;
end $$;
select 'ATT-05.1 QR/manual producer and disabled preference assertions completed' as test_result;
rollback;
