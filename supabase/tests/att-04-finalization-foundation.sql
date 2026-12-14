-- ATT-04.1 rollback-only finalization foundation tests.
begin;
do $$
declare owner_a uuid:='00000000-0000-0000-0000-000000000001'; owner_b uuid:=gen_random_uuid(); staff uuid:=gen_random_uuid(); restricted uuid:=gen_random_uuid();
 ia uuid; ib uuid; ma uuid; mb uuid; ms uuid; mr uuid; sa uuid; sa2 uuid; sb uuid; ca uuid; ca2 uuid; cz uuid; cb uuid; fa uuid; fa2 uuid; fz uuid; fb uuid; pol uuid;
 oa uuid; oa2 uuid; oa3 uuid; ob uuid; oz uuid; tx uuid; txb uuid; bad uuid; al uuid; m date:=(date_trunc('month',now() at time zone 'Asia/Colombo')+interval '1 month')::date; d date[]:=array[m+1,m+8]; x record; teacher_a uuid; teacher_b uuid; past_m date:=(m-interval '2 months')::date; past_o uuid; past_card uuid; sess uuid; sess2 uuid; wrong_date uuid; cancelled uuid; rescheduled uuid; finalised uuid; foreign_session uuid; past_session uuid; inactive_session uuid; next_period uuid; e uuid;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 insert into auth.users(id,email,email_confirmed_at) values(owner_b,'alloc-owner-b@example.invalid',now()),(staff,'alloc-staff@example.invalid',now()),(restricted,'alloc-restricted@example.invalid',now());
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('PAY-'||gen_random_uuid(),'Allocation A','Synthetic','a@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('PAY-'||gen_random_uuid(),'Allocation B','Synthetic','b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,owner_a,'OWNER_ADMIN','ACTIVE',now()) returning id into ma;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ib,owner_b,'OWNER_ADMIN','ACTIVE',now()) returning id into mb;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,staff,'ADMIN_STAFF','ACTIVE',now()) returning id into ms;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,restricted,'ADMIN_STAFF','ACTIVE',now()) returning id into mr;
 insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,ms,'PAYMENT_RECORD',ma);
 insert into public.students(institute_id,student_code,full_name) values(ia,'ALLOC-A','Synthetic A') returning id into sa;
 insert into public.students(institute_id,student_code,full_name) values(ia,'ALLOC-A2','Synthetic A2') returning id into sa2;
 insert into public.students(institute_id,student_code,full_name) values(ib,'ALLOC-B','Synthetic B') returning id into sb;
 insert into public.classes(institute_id,class_code,name,subject) values(ia,'ALLOC-A','Synthetic A','Math') returning id into ca;
 insert into public.classes(institute_id,class_code,name,subject) values(ia,'ALLOC-A2','Synthetic A2','Math') returning id into ca2;
 insert into public.classes(institute_id,class_code,name,subject) values(ia,'ALLOC-Z','Synthetic Zero','Math') returning id into cz;
 insert into public.classes(institute_id,class_code,name,subject) values(ib,'ALLOC-B','Synthetic B','Math') returning id into cb;
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,created_by_membership_id) values(ia,ca,2000,'MONTHLY','{"day":31}',past_m,ma) returning id into fa;
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,created_by_membership_id) values(ia,ca2,2000,'MONTHLY','{"day":31}',m,ma) returning id into fa2;
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,created_by_membership_id) values(ia,cz,2000,'MONTHLY','{"day":31}',m,ma) returning id into fz;
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,created_by_membership_id) values(ib,cb,9000,'MONTHLY','{"day":31}',m,mb) returning id into fb;
 insert into public.monthly_fee_policies(institute_id,class_id,effective_from,mode,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,created_by_membership_id)
 values(ia,cz,m,'CUSTOM',true,50,0,ma) returning id into pol;
 -- Trusted synthetic snapshots; generation is separately tested.
 for x in select * from (values
   (ia,ca,sa,fa,ma,60,1200::numeric,1),
   (ia,ca2,sa,fa2,ma,100,2000::numeric,2),
   (ia,ca,sa2,fa,ma,100,2000::numeric,2),
   (ib,cb,sb,fb,mb,100,9000::numeric,2),
   (ia,cz,sa,fz,ma,0,0::numeric,1)
 ) as v(i,c,s,f,a,rate,amt,eligible) loop
   insert into public.fee_obligations(institute_id,class_id,student_id,period_start,period_end,fee_setting_id,policy_id,policy_source,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,scheduled_dates,eligible_dates,scheduled_days,eligible_days,rate_percent,base_amount,amount,due_date,created_by_membership_id)
   values(x.i,x.c,x.s,m,(m+interval '1 month')::date,x.f,case when x.rate=0 then pol else null end,case when x.rate=0 then 'CLASS' else 'SYSTEM_DEFAULT' end,true,50,case when x.rate=0 then 0 else 60 end,d,case when x.eligible=1 then array[d[1]] else d end,2,x.eligible,x.rate,case when x.i=ib then 9000 else 2000 end,x.amt,(m+interval '1 month')::date-1,x.a);
 end loop;
 select id into oa from public.fee_obligations where institute_id=ia and student_id=sa and class_id=ca;
 select id into oa2 from public.fee_obligations where institute_id=ia and student_id=sa and class_id=ca2;
 select id into oa3 from public.fee_obligations where institute_id=ia and student_id=sa2 and class_id=ca;
 select id into oz from public.fee_obligations where institute_id=ia and student_id=sa and class_id=cz;
 select id into ob from public.fee_obligations where institute_id=ib and student_id=sb and class_id=cb;
 -- Separate historical positive obligation to test derived expiry.
 insert into public.fee_obligations(institute_id,class_id,student_id,period_start,period_end,fee_setting_id,policy_id,policy_source,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,scheduled_dates,eligible_dates,scheduled_days,eligible_days,rate_percent,base_amount,amount,due_date,created_by_membership_id)
 values(ia,ca,sa2,past_m,(past_m+interval '1 month')::date,fa,null,'SYSTEM_DEFAULT',true,50,60,array[past_m+1,past_m+8],array[past_m+1,past_m+8],2,2,100,2000,2000,(past_m+interval '1 month')::date-1,ma) returning id into past_o;
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,sa,ca,m,(m+interval '1 month')::date,ma),(ia,sa,ca2,m,(m+interval '1 month')::date,ma);
 insert into public.teachers(institute_id,teacher_code,full_name) values(ia,'CARD-A','Teacher Alpha') returning id into teacher_a;
 insert into public.teachers(institute_id,teacher_code,full_name) values(ia,'CARD-B','Teacher Beta') returning id into teacher_b;
 insert into public.class_teacher_assignments(institute_id,class_id,teacher_id,effective_from,effective_to)
 values(ia,ca,teacher_a,m,null),(ia,ca,teacher_b,m,null);
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ib,sb,cb,m,(m+interval '1 month')::date,mb);
 insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,mr,'ATTENDANCE_RECORD',ma);
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ia,ca,m+1,((m+1)+time '10:00') at time zone 'Asia/Colombo',((m+1)+time '11:00') at time zone 'Asia/Colombo','Scan room') returning id into sess;
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ia,ca2,m+1,((m+1)+time '12:00') at time zone 'Asia/Colombo',((m+1)+time '13:00') at time zone 'Asia/Colombo','Scan other room') returning id into sess2;
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ia,ca,m+8,((m+8)+time '10:00') at time zone 'Asia/Colombo',((m+8)+time '11:00') at time zone 'Asia/Colombo','Scan room') returning id into wrong_date;
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ia,ca,(m+interval '1 month')::date,(((m+interval '1 month')::date)+time '10:00') at time zone 'Asia/Colombo',(((m+interval '1 month')::date)+time '11:00') at time zone 'Asia/Colombo','Scan room') returning id into next_period;
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name,status)
 values(ia,ca,m+1,((m+1)+time '14:00') at time zone 'Asia/Colombo',((m+1)+time '15:00') at time zone 'Asia/Colombo','Scan room','CANCELLED') returning id into cancelled;
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name,status)
 values(ia,ca,m+1,((m+1)+time '16:00') at time zone 'Asia/Colombo',((m+1)+time '17:00') at time zone 'Asia/Colombo','Scan room','RESCHEDULED') returning id into rescheduled;
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name,status,finalised_at)
 values(ia,ca,m+1,((m+1)+time '18:00') at time zone 'Asia/Colombo',((m+1)+time '19:00') at time zone 'Asia/Colombo','Scan room','COMPLETED',now()) returning id into finalised;
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ib,cb,m+1,((m+1)+time '10:00') at time zone 'Asia/Colombo',((m+1)+time '11:00') at time zone 'Asia/Colombo','Scan foreign room') returning id into foreign_session;
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ia,ca,past_m+1,((past_m+1)+time '10:00') at time zone 'Asia/Colombo',((past_m+1)+time '11:00') at time zone 'Asia/Colombo','Scan past room') returning id into past_session;
 perform set_config('attfinal.class',ca::text,true); perform set_config('attfinal.class2',ca2::text,true); perform set_config('attfinal.foreign_class',cb::text,true);
 perform set_config('attfinal.session',sess::text,true); perform set_config('attfinal.session2',sess2::text,true);
 perform set_config('attfinal.uncovered',wrong_date::text,true); perform set_config('attfinal.next_period',next_period::text,true);
 perform set_config('attfinal.cancelled',cancelled::text,true); perform set_config('attfinal.rescheduled',rescheduled::text,true);
 perform set_config('attfinal.finalised',finalised::text,true); perform set_config('attfinal.foreign_session',foreign_session::text,true); perform set_config('attfinal.past_session',past_session::text,true);
 insert into auth.sessions(id,user_id) values(gen_random_uuid(),staff),(gen_random_uuid(),restricted),(gen_random_uuid(),owner_b);
 perform set_config('attfinal.past_o',past_o::text,true);
 perform set_config('attfinal.ia',ia::text,true); perform set_config('attfinal.ib',ib::text,true);
 perform set_config('attfinal.sa',sa::text,true); perform set_config('attfinal.sa2',sa2::text,true); perform set_config('attfinal.sb',sb::text,true);
 perform set_config('attfinal.oa',oa::text,true); perform set_config('attfinal.oa2',oa2::text,true); perform set_config('attfinal.oa3',oa3::text,true); perform set_config('attfinal.ob',ob::text,true); perform set_config('attfinal.oz',oz::text,true);
 perform set_config('attfinal.ma',ma::text,true); perform set_config('attfinal.ms',ms::text,true);
 perform set_config('attfinal.staff',staff::text,true); perform set_config('attfinal.restricted',restricted::text,true); perform set_config('attfinal.ownerb',owner_b::text,true);
 perform set_config('attfinal.ss',(select id::text from auth.sessions where user_id=staff limit 1),true);
 perform set_config('attfinal.rs',(select id::text from auth.sessions where user_id=restricted limit 1),true);
 perform set_config('attfinal.bs',(select id::text from auth.sessions where user_id=owner_b limit 1),true);
end $$;
-- Add a current-day session and paid coverage for two distinct students.
do $$
declare ia uuid:=current_setting('attfinal.ia')::uuid; ca uuid:=current_setting('attfinal.class')::uuid;
 ma uuid:=current_setting('attfinal.ma')::uuid; sa uuid:=current_setting('attfinal.sa')::uuid;
 sa2 uuid:=current_setting('attfinal.sa2')::uuid;
 today date:=(clock_timestamp() at time zone 'Asia/Colombo')::date;
 m date:=date_trunc('month',today)::date; n date:=(m+interval '1 month')::date;
 fa uuid; o1 uuid; o2 uuid; sid uuid;
begin
 select id into fa from public.class_fee_settings where institute_id=ia and class_id=ca;
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,sa,ca,m,n,ma),(ia,sa2,ca,m,n,ma);
 insert into public.fee_obligations(institute_id,class_id,student_id,period_start,period_end,fee_setting_id,policy_id,policy_source,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,scheduled_dates,eligible_dates,scheduled_days,eligible_days,rate_percent,base_amount,amount,due_date,created_by_membership_id)
 values(ia,ca,sa,m,n,fa,null,'SYSTEM_DEFAULT',true,50,60,array[today],array[today],1,1,100,2000,2000,n-1,ma) returning id into o1;
 insert into public.fee_obligations(institute_id,class_id,student_id,period_start,period_end,fee_setting_id,policy_id,policy_source,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,scheduled_dates,eligible_dates,scheduled_days,eligible_days,rate_percent,base_amount,amount,due_date,created_by_membership_id)
 values(ia,ca,sa2,m,n,fa,null,'SYSTEM_DEFAULT',true,50,60,array[today],array[today],1,1,100,2000,2000,n-1,ma) returning id into o2;
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ia,ca,today,today::timestamp at time zone 'Asia/Colombo',((today+1)::timestamp at time zone 'Asia/Colombo')-interval '1 microsecond','Attendance CI room') returning id into sid;
 perform set_config('attfinal.today_session',sid::text,true);
 perform set_config('attfinal.today_o1',o1::text,true);
 perform set_config('attfinal.today_o2',o2::text,true);
end $$;
-- A current-day enrolment with no generated fee and a separate zero-fee roster.
do $$
declare ia uuid:=current_setting('attfinal.ia')::uuid; ca uuid:=current_setting('attfinal.class')::uuid;
 ma uuid:=current_setting('attfinal.ma')::uuid; s3 uuid; cz uuid; sid uuid;
 today date:=(clock_timestamp() at time zone 'Asia/Colombo')::date;
 m date:=date_trunc('month',today)::date; n date:=(m+interval '1 month')::date;
begin
 insert into public.students(institute_id,student_code,full_name) values(ia,'ALLOC-A3','Synthetic Unbilled') returning id into s3;
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,s3,ca,today,n,ma);
 select id into cz from public.classes where institute_id=ia and class_code='ALLOC-Z';
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,current_setting('attfinal.sa')::uuid,cz,n,(n+interval '1 month')::date,ma);
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ia,cz,n+1,((n+1)+time '08:00') at time zone 'Asia/Colombo',((n+1)+time '09:00') at time zone 'Asia/Colombo','Zero fee room') returning id into sid;
 perform set_config('attfinal.s3',s3::text,true); perform set_config('attfinal.cz',cz::text,true); perform set_config('attfinal.zero_session',sid::text,true);
end $$;
-- Use real QR writer to prove the existing Present and its exact audit survive.
set local role authenticated;
do $$
declare ia uuid:=current_setting('attfinal.ia')::uuid; p jsonb; r jsonb;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 p:=public.record_cash_payment(ia,current_setting('attfinal.sa')::uuid,array[current_setting('attfinal.today_o1')::uuid],gen_random_uuid(),2000);
 if p->>'status'<>'CREATED' then raise exception 'Fixture payment failed'; end if;
 p:=public.issue_class_card(ia,current_setting('attfinal.today_o1')::uuid);
 r:=public.record_card_attendance(ia,current_setting('attfinal.class')::uuid,current_setting('attfinal.today_session')::uuid,p->>'qr_token','QR_SCAN');
 if r->>'status'<>'RECORDED' then raise exception 'Fixture check-in failed'; end if;
 perform set_config('attfinal.present',(r->'attendance')::text,true);
 begin perform 1 from app_private.session_finalizations; raise exception 'Client read finalization storage'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$
declare ia uuid:=current_setting('attfinal.ia')::uuid; ca uuid:=current_setting('attfinal.class')::uuid;
 ma uuid:=current_setting('attfinal.ma')::uuid; ms uuid:=current_setting('attfinal.ms')::uuid;
 sa uuid:=current_setting('attfinal.sa')::uuid; sa2 uuid:=current_setting('attfinal.sa2')::uuid;
 sid uuid:=current_setting('attfinal.past_session')::uuid; future uuid:=current_setting('attfinal.session')::uuid;
 e1 uuid; e2 uuid; m date; n date; stamped timestamptz; fid uuid; rid uuid; d text;
begin
 select date_trunc('month',session_date)::date into m from public.sessions where id=sid;
 n:=(m+interval '1 month')::date;
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,sa,ca,m,n,ma) returning id into e1;
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,sa2,ca,m,n,ma) returning id into e2;
 -- Neither historical student has settled coverage for this past session;
 -- absence is based on date-effective enrolment, not payment.
 begin
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,status,method,recorded_by_membership_id)
 values(ia,ca,sid,sa,e1,'ABSENT','FINALIZATION',ma);
 raise exception 'Absence before finalization allowed';
 exception when check_violation then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'ATTENDANCE_FINALIZATION_REQUIRED' then raise; end if; end;
 begin
 update public.sessions set status='COMPLETED',finalised_at=clock_timestamp() where id=future returning finalised_at into stamped;
 insert into app_private.session_finalizations(institute_id,class_id,session_id,finalised_by_membership_id,finalised_at)
 values(ia,ca,future,ma,stamped);
 raise exception 'Future session finalized';
 exception when check_violation then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'ATTENDANCE_FINALIZATION_REQUIRED' then raise; end if; end;
 update public.sessions set status='COMPLETED',finalised_at=clock_timestamp() where id=sid returning finalised_at into stamped;
 begin
 insert into app_private.session_finalizations(institute_id,class_id,session_id,finalised_by_membership_id,finalised_at)
 values(ia,ca,sid,ms,stamped);
 raise exception 'Payment-only staff finalization allowed';
 exception when insufficient_privilege then null; end;
 begin
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,status,method,recorded_by_membership_id)
 values(ia,ca,sid,sa,e1,'ABSENT','FINALIZATION',ma);
 raise exception 'Absence without finalization evidence allowed';
 exception when check_violation then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'ATTENDANCE_FINALIZATION_REQUIRED' then raise; end if; end;
 insert into app_private.session_finalizations(institute_id,class_id,session_id,finalised_by_membership_id,finalised_at)
 values(ia,ca,sid,ma,stamped) returning id into fid;
 begin
 insert into app_private.session_finalizations(institute_id,class_id,session_id,finalised_by_membership_id,finalised_at)
 values(ia,ca,sid,ma,stamped);
 raise exception 'Duplicate finalization allowed';
 exception when unique_violation then null; end;
 begin
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,status,method,recorded_by_membership_id)
 values(ia,ca,sid,sa,e2,'ABSENT','FINALIZATION',ma);
 raise exception 'Mismatched absence enrolment allowed';
 exception when check_violation then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'ATTENDANCE_ENROLMENT_INACTIVE' then raise; end if; end;
 begin
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,status,method,recorded_by_membership_id,obligation_id)
 values(ia,ca,sid,sa2,e2,'ABSENT','FINALIZATION',ma,current_setting('attfinal.past_o')::uuid);
 raise exception 'Absence with obligation allowed';
 exception when check_violation then null; end;
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,status,method,recorded_by_membership_id,recorded_at)
 values(ia,ca,sid,sa,e1,'ABSENT','FINALIZATION',ma,'2000-01-01T00:00:00Z') returning id into rid;
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,status,method,recorded_by_membership_id)
 values(ia,ca,sid,sa2,e2,'ABSENT','FINALIZATION',ma);
 if not exists(select 1 from app_private.attendance_records where id=rid and recorded_at=stamped and obligation_id is null and card_id is null) then raise exception 'Absence metadata incorrect'; end if;
 begin
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,status,method,recorded_by_membership_id)
 values(ia,ca,sid,sa,e1,'ABSENT','FINALIZATION',ma);
 raise exception 'Duplicate absence allowed'; exception when unique_violation then null; end;
 begin update app_private.session_finalizations set finalised_at=clock_timestamp() where id=fid; raise exception 'Finalization mutable'; exception when object_not_in_prerequisite_state then null; end;
 begin delete from app_private.session_finalizations where id=fid; raise exception 'Finalization deletable'; exception when object_not_in_prerequisite_state then null; end;
 begin update public.sessions set finalised_at=null,status='SCHEDULED' where id=sid; raise exception 'Finalized session reopened'; exception when object_not_in_prerequisite_state then null; end;
 begin update app_private.attendance_records set status='PRESENT' where id=rid; raise exception 'Absence silently changed'; exception when object_not_in_prerequisite_state then null; end;
end $$;
set local role authenticated;
do $$ declare r jsonb;
begin
 r:=public.get_session_attendance_register(current_setting('attfinal.ia')::uuid,current_setting('attfinal.class')::uuid,current_setting('attfinal.past_session')::uuid);
 if r->'summary'->>'absent_count'<>'2' or r->'summary'->>'not_marked_count'<>'0' or r->'items'->0->>'payment_status'<>'NOT_GENERATED' or r->'items'->1->>'payment_status'<>'UNPAID' then raise exception 'Historical absence register mismatch'; end if;
end $$;
reset role;
set constraints all immediate;
do $$ begin
 if (select count(*) from app_private.session_finalizations)<>1 or (select count(*) from app_private.attendance_records)<>3 or (select count(*) from public.payment_transactions)<>1 or (select count(*) from public.payment_allocations)<>1 or (select count(*) from public.audit_events)<>3 then raise exception 'Unexpected foundation fixture totals'; end if;
 if not exists(select 1 from app_private.attendance_records a join public.audit_events e on e.entity_id=a.id and e.institute_id=a.institute_id where to_jsonb(a)=current_setting('attfinal.present')::jsonb and e.action='RECORD_CARD_ATTENDANCE' and e.after_data=to_jsonb(a)) then raise exception 'Present record or original audit changed'; end if;
 if has_table_privilege('authenticated','app_private.session_finalizations','SELECT,INSERT,UPDATE,DELETE,TRUNCATE') or has_table_privilege('anon','app_private.session_finalizations','SELECT,INSERT,UPDATE,DELETE,TRUNCATE') or has_function_privilege('authenticated','app_private.guard_finalization_insert()','EXECUTE') or not (select relrowsecurity from pg_class where oid='app_private.session_finalizations'::regclass) then raise exception 'Finalization storage privileges incorrect'; end if;
end $$;
select 'ATT-04.1 finalization storage assertions completed' as test_result;
rollback;
