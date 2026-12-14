-- Disposable ATT-03 fixture, before authenticated attendance writers.
do $$
declare i uuid:=current_setting('attmanual.ia')::uuid; m uuid; g uuid;
 s uuid:=current_setting('attmanual.sa')::uuid; s2 uuid:=current_setting('attmanual.sa2')::uuid;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 select id into strict m from public.institute_memberships where institute_id=i and role='OWNER_ADMIN';
 update public.institutes set notification_preferences='{"sms_v1":{"version":1,"attendance_present_enabled":true,"attendance_absent_enabled":false,"requested_sms_sender":null}}' where id=i;
 insert into public.guardians(institute_id,full_name,phone_e164) values(i,'Synthetic Guardian','+94700000002') returning id into g;
 insert into public.student_guardians(institute_id,student_id,guardian_id) values(i,s,g),(i,s2,g);
 insert into public.student_notification_recipients(institute_id,student_id,purpose,recipient_type,guardian_id,channel,destination,permission_status,permission_recorded_at,permission_recorded_by_membership_id,contact_verified_at,contact_verified_by_membership_id)
 values(i,s,'ATTENDANCE','GUARDIAN',g,'SMS','+94700000002','RECORDED',clock_timestamp(),m,clock_timestamp(),m),
 (i,s2,'ATTENDANCE','GUARDIAN',g,'SMS','+94700000002','RECORDED',clock_timestamp(),m,clock_timestamp(),m);
 update public.student_notification_recipients set active=false,permission_status='REVOKED',updated_at=clock_timestamp()
 where institute_id=i and student_id=s2 and purpose='ATTENDANCE';
end $$;
