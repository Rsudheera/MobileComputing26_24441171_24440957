-- Append after the original ATT-04.3 correction assertions. Its forced
-- audit failure, replay, held-session and correction tests remain intact.
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; qr uuid:=(current_setting('attclose.present')::jsonb->>'id')::uuid;
 historical uuid:=(current_setting('attclose.historical_present')::jsonb->>'id')::uuid;
 paid_absent uuid:=current_setting('attclose.absent_paid')::uuid; unbilled uuid:=current_setting('attclose.absent_unbilled')::uuid;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 if (select count(*) from app_private.notification_events where event_type='ATTENDANCE_PRESENT')<>1
 or (select count(*) from app_private.notification_events where event_type='ATTENDANCE_ABSENT')<>2
 or (select count(*) from app_private.notification_events where event_type='PAYMENT_CONFIRMED')<>3
 or (select count(*) from app_private.notification_deliveries)<>6 then raise exception 'Attendance producer counts incorrect'; end if;
 if exists(select 1 from app_private.notification_events where attendance_id=historical)
 or exists(select 1 from app_private.notification_events e join app_private.attendance_records a on a.id=e.attendance_id and a.institute_id=e.institute_id join public.sessions s on s.id=a.session_id and s.institute_id=a.institute_id where s.status not in ('SCHEDULED','COMPLETED'))
 or exists(select 1 from app_private.notification_events e join app_private.attendance_records a on a.id=e.attendance_id and a.institute_id=e.institute_id where e.source_id<>a.id or e.occurred_at<>a.recorded_at or e.source_actor_membership_id<>a.recorded_by_membership_id or e.event_type is distinct from 'ATTENDANCE_'||a.status) then raise exception 'Historical/cancelled/corrected source incorrectly captured'; end if;
 if (select count(*) from app_private.notification_events e join app_private.notification_deliveries d on d.institute_id=e.institute_id and d.event_id=e.id where e.institute_id=i and e.attendance_id in(qr,paid_absent) and e.notification_enabled and d.initial_status='QUEUED' and d.destination='+94700000002' and d.recipient_snapshot->>'recipient_type'='GUARDIAN' and d.recipient_snapshot->>'permission_status'='RECORDED' and d.message_body is not null and d.initial_attempt_count=0 and d.initial_provider_reference is null)<>2 then raise exception 'Permitted guardian check-in/absence not queued'; end if;
 if not exists(select 1 from app_private.notification_events e join app_private.notification_deliveries d on d.institute_id=e.institute_id and d.event_id=e.id where e.institute_id=i and e.attendance_id=unbilled and e.event_type='ATTENDANCE_ABSENT' and e.notification_enabled and d.initial_status='FAILED' and d.initial_failure_code='RECIPIENT_UNAVAILABLE' and d.destination is null and d.message_body is null) then raise exception 'Missing guardian failure missing'; end if;
 if exists(select 1 from app_private.notification_events e join app_private.attendance_records a on a.institute_id=e.institute_id and a.id=e.attendance_id where e.event_type='ATTENDANCE_ABSENT' and not exists(select 1 from app_private.session_finalizations f where f.institute_id=a.institute_id and f.session_id=a.session_id and f.finalised_at=a.recorded_at)) then raise exception 'Absence without committed closure evidence'; end if;
 if exists(select 1 from app_private.notification_dispatch_attempts) or exists(select 1 from app_private.notification_simulation_schedules) then raise exception 'Unexpected delivery activation'; end if;
 if has_function_privilege('anon','app_private.capture_notification_event(uuid,text,uuid)','EXECUTE') or has_function_privilege('authenticated','app_private.capture_notification_event(uuid,text,uuid)','EXECUTE') then raise exception 'Capture permission regression'; end if;
end $$;
select 'ATT-05.1 held-session absence and correction boundary assertions completed' as test_result;
rollback;
