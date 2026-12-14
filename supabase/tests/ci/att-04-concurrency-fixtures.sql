-- Additional past-session fixtures. Disposable CI clone only.
begin;
do $$
declare ia uuid; ib uuid; ca uuid; cb uuid; sa uuid; sa2 uuid; sb uuid; ma uuid; mb uuid; m date; n date; past_id uuid; fa uuid;
begin
 if current_database()<>'att04_ci' then raise exception 'CI only'; end if;
 select id into ia from public.institutes where name='Allocation A';
 select id into ib from public.institutes where name='Allocation B';
 select id into ca from public.classes where institute_id=ia and class_code='ALLOC-A';
 select id into cb from public.classes where institute_id=ib and class_code='ALLOC-B';
 select id into sa from public.students where institute_id=ia and student_code='ALLOC-A';
 select id into sa2 from public.students where institute_id=ia and student_code='ALLOC-A2';
 select id into sb from public.students where institute_id=ib and student_code='ALLOC-B';
 select id into ma from public.institute_memberships where institute_id=ia and role='OWNER_ADMIN';
 select id into mb from public.institute_memberships where institute_id=ib and role='OWNER_ADMIN';
 select id,date_trunc('month',session_date)::date into past_id,m from public.sessions where institute_id=ia and venue_name='Scan past room';
 n:=(m+interval '1 month')::date;
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,sa,ca,m,n,ma),(ia,sa2,ca,m,n,ma),(ib,sb,cb,m,n,mb);
 insert into public.fee_obligations(institute_id,class_id,student_id,period_start,period_end,fee_setting_id,policy_id,policy_source,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,scheduled_dates,eligible_dates,scheduled_days,eligible_days,rate_percent,base_amount,amount,due_date,created_by_membership_id)
 select institute_id,class_id,sa,period_start,period_end,fee_setting_id,policy_id,policy_source,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,scheduled_dates,eligible_dates,scheduled_days,eligible_days,rate_percent,base_amount,amount,due_date,created_by_membership_id
 from public.fee_obligations where institute_id=ia and class_id=ca and student_id=sa2 and period_start=m;
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ib,cb,m+1,((m+1)+time '10:00') at time zone 'Asia/Colombo',((m+1)+time '11:00') at time zone 'Asia/Colombo','Finalization CI foreign room');
 -- Another ended session, used solely for forced incomplete-closure rollback.
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ia,ca,m+8,((m+8)+time '10:00') at time zone 'Asia/Colombo',((m+8)+time '11:00') at time zone 'Asia/Colombo','Finalization CI incomplete room');
end $$;
commit;
