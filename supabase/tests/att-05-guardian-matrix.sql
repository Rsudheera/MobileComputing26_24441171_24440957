-- Original ATT-03 regression already verified real manual/QR, duplicates,
-- foreign/restricted callers, expired session, invalid token and ledger counts.
do $$
declare i uuid:=current_setting('attmanual.ia')::uuid; s uuid:=current_setting('attmanual.sa')::uuid;
 s2 uuid:=current_setting('attmanual.sa2')::uuid; did uuid; rid uuid; gid uuid; aid uuid; p jsonb; baseline jsonb;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 if (select count(*) from app_private.notification_events where event_type='ATTENDANCE_PRESENT')<>2
 or (select count(*) from app_private.notification_events where event_type='ATTENDANCE_ABSENT')<>0 then raise exception 'Unexpected notification count'; end if;
 select d.id,d.recipient_id,(d.recipient_snapshot->>'guardian_id')::uuid,a.id into strict did,rid,gid,aid
 from app_private.notification_deliveries d join app_private.notification_events e on e.institute_id=d.institute_id and e.id=d.event_id
 join app_private.attendance_records a on a.institute_id=e.institute_id and a.id=e.attendance_id
 where d.institute_id=i and d.student_id=s and a.method='MANUAL_ROSTER' and d.initial_status='QUEUED'
 and d.recipient_snapshot->>'permission_status'='RECORDED' and d.destination='+94700000002';
 if not exists(select 1 from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id and e.institute_id=d.institute_id
 where d.institute_id=i and d.student_id=s2 and e.event_type='ATTENDANCE_PRESENT' and d.initial_status='FAILED'
 and d.initial_failure_code='RECIPIENT_UNAVAILABLE' and d.destination is null and d.message_body is null) then raise exception 'Revoked consent did not fail closed'; end if;
 if app_private.notification_reservation_failure(i,did) is not null then raise exception 'Valid guardian rejected'; end if;
 select to_jsonb(d) into baseline from app_private.notification_deliveries d where id=did;
 -- Roll back each isolated dispatch-time change. Captured snapshot must not change.
 begin
  update public.institutes set notification_preferences=jsonb_set(notification_preferences,'{sms_v1,attendance_present_enabled}','false') where id=i;
  if app_private.notification_reservation_failure(i,did) is distinct from 'PREFERENCE_CHANGED' then raise exception 'Preference revocation not fenced'; end if;
  raise sqlstate 'PZ001';
 exception when sqlstate 'PZ001' then null; end;
 begin
  update public.student_notification_recipients set active=false,permission_status='REVOKED',updated_at=clock_timestamp() where id=rid;
  if app_private.notification_reservation_failure(i,did) is distinct from 'RECIPIENT_CHANGED' then raise exception 'Consent revocation not fenced'; end if;
  p:=app_private.capture_notification_event(i,'ATTENDANCE_PRESENT',aid);
  if p->>'status' is distinct from 'EXISTING' or p->'summary'->>'queued_count' is distinct from '1' then raise exception 'Replay changed snapshot'; end if;
  raise sqlstate 'PZ001';
 exception when sqlstate 'PZ001' then null; end;
 -- The contact guard must reject changes while a designated selection is active.
 begin
  update public.guardians set phone_e164='+94700000003' where id=gid;
  raise exception 'Active recipient contact change accepted';
 exception when invalid_parameter_value then
  if sqlerrm is distinct from 'Revoke active recipient selections before guardian contact change or archive' then raise; end if;
 end;
 if app_private.notification_reservation_failure(i,did) is not null then raise exception 'Rejected phone change altered valid delivery'; end if;
 begin
  update public.student_notification_recipients set active=false,permission_status='REVOKED',updated_at=clock_timestamp()
  where institute_id=i and guardian_id=gid and active;
  update public.guardians set phone_e164='+94700000003' where id=gid;
  if not exists(select 1 from public.guardians where id=gid and phone_e164='+94700000003') then raise exception 'Guardian contact not changed after revocation'; end if;
  if app_private.notification_reservation_failure(i,did) is distinct from 'RECIPIENT_CHANGED' then raise exception 'Changed guardian phone not fenced'; end if;
  raise sqlstate 'PZ001';
 exception when sqlstate 'PZ001' then null; end;
 -- Respect the supported unlink sequence (revoke before unlink).
 begin
  update public.student_notification_recipients set active=false,permission_status='REVOKED',updated_at=clock_timestamp()
  where institute_id=i and student_id=s and guardian_id=gid and active;
  update public.student_guardians set active=false,is_primary=false,updated_at=clock_timestamp()
  where institute_id=i and student_id=s and guardian_id=gid;
  if not exists(select 1 from public.student_guardians where institute_id=i and student_id=s and guardian_id=gid and not active) then raise exception 'Guardian relationship not unlinked after revocation'; end if;
  if app_private.notification_reservation_failure(i,did) is distinct from 'RECIPIENT_CHANGED' then raise exception 'Unlinked guardian not fenced'; end if;
  raise sqlstate 'PZ001';
 exception when sqlstate 'PZ001' then null; end;
 if app_private.notification_reservation_failure(i,did) is not null
 or (select to_jsonb(d) from app_private.notification_deliveries d where id=did) is distinct from baseline
 or (select count(*) from app_private.notification_events where event_type='ATTENDANCE_PRESENT')<>2
 or exists(select 1 from app_private.notification_dispatch_attempts) then raise exception 'Evidence or attempts changed'; end if;
end $$;
select 'ATT-05.2 guardian consent, preference, phone and link fences passed' as test_result;
rollback;
