-- ATT-03.1 rollback-only session attendance register tests.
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
 perform set_config('attreg.class',ca::text,true); perform set_config('attreg.class2',ca2::text,true); perform set_config('attreg.foreign_class',cb::text,true);
 perform set_config('attreg.session',sess::text,true); perform set_config('attreg.session2',sess2::text,true);
 perform set_config('attreg.uncovered',wrong_date::text,true); perform set_config('attreg.next_period',next_period::text,true);
 perform set_config('attreg.cancelled',cancelled::text,true); perform set_config('attreg.rescheduled',rescheduled::text,true);
 perform set_config('attreg.finalised',finalised::text,true); perform set_config('attreg.foreign_session',foreign_session::text,true); perform set_config('attreg.past_session',past_session::text,true);
 insert into auth.sessions(id,user_id) values(gen_random_uuid(),staff),(gen_random_uuid(),restricted),(gen_random_uuid(),owner_b);
 perform set_config('attreg.past_o',past_o::text,true);
 perform set_config('attreg.ia',ia::text,true); perform set_config('attreg.ib',ib::text,true);
 perform set_config('attreg.sa',sa::text,true); perform set_config('attreg.sa2',sa2::text,true); perform set_config('attreg.sb',sb::text,true);
 perform set_config('attreg.oa',oa::text,true); perform set_config('attreg.oa2',oa2::text,true); perform set_config('attreg.oa3',oa3::text,true); perform set_config('attreg.ob',ob::text,true); perform set_config('attreg.oz',oz::text,true);
 perform set_config('attreg.ma',ma::text,true); perform set_config('attreg.ms',ms::text,true);
 perform set_config('attreg.staff',staff::text,true); perform set_config('attreg.restricted',restricted::text,true); perform set_config('attreg.ownerb',owner_b::text,true);
 perform set_config('attreg.ss',(select id::text from auth.sessions where user_id=staff limit 1),true);
 perform set_config('attreg.rs',(select id::text from auth.sessions where user_id=restricted limit 1),true);
 perform set_config('attreg.bs',(select id::text from auth.sessions where user_id=owner_b limit 1),true);
end $$;
-- Add a current-day session and paid coverage for two distinct students.
do $$
declare ia uuid:=current_setting('attreg.ia')::uuid; ca uuid:=current_setting('attreg.class')::uuid;
 ma uuid:=current_setting('attreg.ma')::uuid; sa uuid:=current_setting('attreg.sa')::uuid;
 sa2 uuid:=current_setting('attreg.sa2')::uuid;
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
 perform set_config('attreg.today_session',sid::text,true);
 perform set_config('attreg.today_o1',o1::text,true);
 perform set_config('attreg.today_o2',o2::text,true);
end $$;
-- A current-day enrolment with no generated fee and a separate zero-fee roster.
do $$
declare ia uuid:=current_setting('attreg.ia')::uuid; ca uuid:=current_setting('attreg.class')::uuid;
 ma uuid:=current_setting('attreg.ma')::uuid; s3 uuid; cz uuid; sid uuid;
 today date:=(clock_timestamp() at time zone 'Asia/Colombo')::date;
 m date:=date_trunc('month',today)::date; n date:=(m+interval '1 month')::date;
begin
 insert into public.students(institute_id,student_code,full_name) values(ia,'ALLOC-A3','Synthetic Unbilled') returning id into s3;
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,s3,ca,today,n,ma);
 select id into cz from public.classes where institute_id=ia and class_code='ALLOC-Z';
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,current_setting('attreg.sa')::uuid,cz,n,(n+interval '1 month')::date,ma);
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ia,cz,n+1,((n+1)+time '08:00') at time zone 'Asia/Colombo',((n+1)+time '09:00') at time zone 'Asia/Colombo','Zero fee room') returning id into sid;
 perform set_config('attreg.s3',s3::text,true); perform set_config('attreg.cz',cz::text,true); perform set_config('attreg.zero_session',sid::text,true);
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('attreg.ia')::uuid; ib uuid:=current_setting('attreg.ib')::uuid;
 ca uuid:=current_setting('attreg.class')::uuid; ca2 uuid:=current_setting('attreg.class2')::uuid;
 sa uuid:=current_setting('attreg.sa')::uuid; sa2 uuid:=current_setting('attreg.sa2')::uuid; s3 uuid:=current_setting('attreg.s3')::uuid;
 sid uuid:=current_setting('attreg.today_session')::uuid; o1 uuid:=current_setting('attreg.today_o1')::uuid; o2 uuid:=current_setting('attreg.today_o2')::uuid;
 r jsonb; p jsonb; row1 jsonb; old_card uuid; eid uuid; cur jsonb;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 r:=public.get_session_attendance_register(ia,ca,sid);
 if (r->'summary'->>'roster_count')::int<>3 or (r->'summary'->>'not_marked_count')::int<>3
 or (r->'summary'->>'present_count')::int<>0 or (r->'summary'->>'absent_count')::int<>0
 or r->'items'->0->>'payment_status'<>'UNPAID' or r->'items'->1->>'payment_status'<>'UNPAID'
 or r->'items'->2->>'payment_status'<>'NOT_GENERATED' or r->'items'->2->'obligation_id' is distinct from 'null'::jsonb
 or r->'register_available' is distinct from 'true'::jsonb or r->'new_check_in_window_open' is distinct from 'true'::jsonb then raise exception 'Initial roster mismatch'; end if;
 r:=public.get_session_attendance_register(ia,ca,sid,'  uNbIlLeD  ');
 if jsonb_array_length(r->'items')<>1 or (r->'items'->0->>'student_id')::uuid<>s3 or (r->>'matched_count')::int<>1 or (r->'summary'->>'roster_count')::int<>3 then raise exception 'Literal search/summary mismatch'; end if;
 r:=public.get_session_attendance_register(ia,ca,sid,'%');
 if r->'items' is distinct from '[]'::jsonb or (r->>'matched_count')::int<>0 then raise exception 'Search treated as wildcard'; end if;
 r:=public.get_session_attendance_register(ia,ca,sid,null,null,null,1);
 cur:=r->'next_cursor';
 if jsonb_array_length(r->'items')<>1 or (r->'items'->0->>'student_id')::uuid<>sa or r->'has_more' is distinct from 'true'::jsonb then raise exception 'First register page mismatch'; end if;
 r:=public.get_session_attendance_register(ia,ca,sid,null,cur->>'after_student_code',(cur->>'after_student_id')::uuid,1);
 cur:=r->'next_cursor';
 if jsonb_array_length(r->'items')<>1 or (r->'items'->0->>'student_id')::uuid<>sa2 or r->'has_more' is distinct from 'true'::jsonb then raise exception 'Second page mismatch'; end if;
 r:=public.get_session_attendance_register(ia,ca,sid,null,cur->>'after_student_code',(cur->>'after_student_id')::uuid,1);
 if jsonb_array_length(r->'items')<>1 or (r->'items'->0->>'student_id')::uuid<>s3 or r->'has_more' is distinct from 'false'::jsonb or r->'next_cursor' is distinct from 'null'::jsonb then raise exception 'Last page mismatch'; end if;
 begin perform public.get_session_attendance_register(ia,ca,sid,null,'ALLOC-A',null); raise exception 'Partial cursor accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.get_session_attendance_register(ia,ca,sid,null,null,null,101); raise exception 'Invalid page accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.get_session_attendance_register(ia,ca,sid,repeat('a',121)); raise exception 'Long search accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.get_session_attendance_register(ia,ca2,sid); raise exception 'Wrong class accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.get_session_attendance_register(ia,ca,current_setting('attreg.foreign_session')::uuid); raise exception 'Foreign session accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.get_session_attendance_register(ib,ca,sid); raise exception 'Foreign tenant accepted'; exception when insufficient_privilege then null; end;
 r:=public.get_session_attendance_register(ia,ca,current_setting('attreg.cancelled')::uuid);
 if r->'register_available' is distinct from 'false'::jsonb or (r->'summary'->>'roster_count')::int<>0 or r->'items' is distinct from '[]'::jsonb then raise exception 'Cancelled session has roster'; end if;
 r:=public.get_session_attendance_register(ia,ca,current_setting('attreg.rescheduled')::uuid);
 if r->'register_available' is distinct from 'false'::jsonb or (r->'summary'->>'roster_count')::int<>0 then raise exception 'Superseded session has roster'; end if;
 r:=public.get_session_attendance_register(ia,ca,current_setting('attreg.finalised')::uuid);
 if r->'register_available' is distinct from 'true'::jsonb or r->'new_check_in_window_open' is distinct from 'false'::jsonb or (r->'summary'->>'not_marked_count')::int<>1 then raise exception 'Finalised preview manufactured absence'; end if;
 r:=public.get_session_attendance_register(ia,current_setting('attreg.cz')::uuid,current_setting('attreg.zero_session')::uuid);
 if jsonb_array_length(r->'items')<>1 or r->'items'->0->>'payment_status'<>'ZERO_FEE' or r->'items'->0->>'attendance_status'<>'NOT_MARKED' then raise exception 'Zero fee roster mismatch'; end if;
 r:=public.get_session_attendance_register(ia,ca2,current_setting('attreg.session2')::uuid);
 if jsonb_array_length(r->'items')<>1 or (r->'items'->0->>'student_id')::uuid<>sa or r->'items'->0->>'payment_status'<>'UNPAID' then raise exception 'Other class roster mismatch'; end if;
 p:=public.record_cash_payment(ia,sa,array[o1],gen_random_uuid(),2000);
 if p->>'status'<>'CREATED' then raise exception 'Payment fixture failed'; end if;
 p:=public.issue_class_card(ia,o1); old_card:=(p->>'card_id')::uuid;
 r:=public.record_card_attendance(ia,ca,sid,p->>'qr_token','QR_SCAN');
 if r->>'status'<>'RECORDED' then raise exception 'Attendance fixture failed'; end if;
 row1:=r->'attendance'; eid:=(row1->>'enrolment_id')::uuid;
 p:=public.change_class_card(ia,old_card,'REPLACE','LOST');
 p:=public.change_class_card(ia,(p->>'card_id')::uuid,'REVOKE','COMPROMISED');
 r:=public.get_session_attendance_register(ia,ca,sid);
 if (r->'summary'->>'present_count')::int<>1 or (r->'summary'->>'not_marked_count')::int<>2 or r->'items'->0->>'payment_status'<>'PAID' or r->'items'->0->>'attendance_status'<>'PRESENT'
 or r->'items'->0->>'attendance_id' is distinct from row1->>'id' or r->'items'->0->>'card_id' is distinct from row1->>'card_id'
 or r->'items'->0->>'recorded_at' is distinct from row1->>'recorded_at' or r->'items'->0->>'recorded_by_membership_id' is distinct from row1->>'recorded_by_membership_id'
 or r->'items'->1->>'payment_status'<>'UNPAID' or r->'items'->1->>'attendance_status'<>'NOT_MARKED' then raise exception 'Payment/attendance history mismatch'; end if;
 if exists(select 1 from jsonb_array_elements(r->'items') j where j?'qr_token' or j?'token_digest' or j?'phone_e164' or j?'email' or j?'amount' or j?'payment_transaction_id') then raise exception 'Sensitive register metadata exposed'; end if;
 -- End the original enrolment on the attended date. Keep the record visible,
 -- but do not count it as currently date-eligible.
 p:=public.enrolment_operation(ia,'WITHDRAW_ENROLMENT',jsonb_build_object('enrolment_id',eid,'end_date',r->>'session_date'));
 if p->>'status'<>'WITHDRAWN' then raise exception 'Withdrawal fixture failed'; end if;
 r:=public.get_session_attendance_register(ia,ca,sid);
 if (r->'summary'->>'roster_count')::int<>3 or (r->'summary'->>'date_eligible_count')::int<>2 or (r->'summary'->>'present_count')::int<>1
 or r->'items'->0->'date_eligible' is distinct from 'false'::jsonb or r->'items'->0->>'attendance_id' is distinct from row1->>'id' then raise exception 'Historical recorded row lost'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('attreg.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attreg.staff'),'role','authenticated','session_id',current_setting('attreg.ss'),'is_anonymous',false)::text,true);
 begin perform public.get_session_attendance_register(ia,ca,sid); raise exception 'Payment-only staff read register'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('attreg.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attreg.restricted'),'role','authenticated','session_id',current_setting('attreg.rs'),'is_anonymous',false)::text,true);
 r:=public.get_session_attendance_register(ia,ca,sid);
 if (r->'summary'->>'present_count')::int<>1 or r->'items'->0->>'payment_status'<>'PAID' then raise exception 'Attendance-only staff denied minimal status'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attreg.restricted'),'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.get_session_attendance_register(ia,ca,sid); raise exception 'Invalid auth session read register'; exception when insufficient_privilege then null; end;
end $$;
reset role;
delete from public.membership_permissions where institute_id=current_setting('attreg.ia')::uuid and permission_code='ATTENDANCE_RECORD';
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub',current_setting('attreg.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attreg.restricted'),'role','authenticated','session_id',current_setting('attreg.rs'),'is_anonymous',false)::text,true);
 begin perform public.get_session_attendance_register(current_setting('attreg.ia')::uuid,current_setting('attreg.class')::uuid,current_setting('attreg.today_session')::uuid); raise exception 'Revoked permission read register'; exception when insufficient_privilege then null; end;
end $$;
reset role;
set constraints all immediate;
do $$ begin
 if (select count(*) from app_private.attendance_records)<>1 or (select count(*) from public.payment_transactions)<>1 or (select count(*) from public.payment_allocations)<>1 or (select sum(amount) from public.payment_transactions)<>2000 or (select count(*) from app_private.class_card_tokens)<>2 or (select count(*) from public.audit_events)<>6 or (select count(*) from public.audit_events where action='RECORD_CARD_ATTENDANCE')<>1 then raise exception 'Register changed business data'; end if;
 if not has_function_privilege('authenticated','public.get_session_attendance_register(uuid,uuid,uuid,text,text,uuid,integer)','EXECUTE') or has_function_privilege('anon','public.get_session_attendance_register(uuid,uuid,uuid,text,text,uuid,integer)','EXECUTE') or has_function_privilege('anon','app_private.get_session_attendance_register(uuid,uuid,uuid,text,text,uuid,integer)','EXECUTE') or has_table_privilege('authenticated','app_private.attendance_records','SELECT,INSERT,UPDATE,DELETE') or (select prosecdef from pg_proc where oid='public.get_session_attendance_register(uuid,uuid,uuid,text,text,uuid,integer)'::regprocedure) then raise exception 'Unexpected register privileges'; end if;
end $$;
select 'ATT-03.1 session register assertions completed' as test_result;
rollback;
