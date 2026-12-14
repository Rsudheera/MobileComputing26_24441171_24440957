-- Insert after ATT-04.3 fixture setup, before its first authenticated request.
-- Use designated synthetic guardian contacts and enable both optional events.
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; m uuid:=current_setting('attclose.ma')::uuid;
 s uuid:=current_setting('attclose.sa')::uuid; s2 uuid:=current_setting('attclose.sa2')::uuid; g uuid;
begin
 if current_database()<>'cls02_ci' or exists(select 1 from app_private.notification_events) then raise exception 'CI setup only'; end if;
 update public.institutes set notification_preferences='{"sms_v1":{"version":1,"attendance_present_enabled":true,"attendance_absent_enabled":true,"requested_sms_sender":null}}' where id=i;
 insert into public.guardians(institute_id,full_name,phone_e164) values(i,'Synthetic Guardian','+94700000002') returning id into g;
 insert into public.student_guardians(institute_id,student_id,guardian_id) values(i,s,g),(i,s2,g);
 insert into public.student_notification_recipients(institute_id,student_id,purpose,recipient_type,guardian_id,channel,destination,permission_status,permission_recorded_at,permission_recorded_by_membership_id,contact_verified_at,contact_verified_by_membership_id)
 values(i,s,'ATTENDANCE','GUARDIAN',g,'SMS','+94700000002','RECORDED',clock_timestamp(),m,clock_timestamp(),m),
 (i,s2,'ATTENDANCE','GUARDIAN',g,'SMS','+94700000002','RECORDED',clock_timestamp(),m,clock_timestamp(),m);
end $$;
