-- ATT-03.2 rollback-only manual roster attendance tests.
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
 perform set_config('attmanual.class',ca::text,true); perform set_config('attmanual.class2',ca2::text,true); perform set_config('attmanual.foreign_class',cb::text,true);
 perform set_config('attmanual.session',sess::text,true); perform set_config('attmanual.session2',sess2::text,true);
 perform set_config('attmanual.uncovered',wrong_date::text,true); perform set_config('attmanual.next_period',next_period::text,true);
 perform set_config('attmanual.cancelled',cancelled::text,true); perform set_config('attmanual.rescheduled',rescheduled::text,true);
 perform set_config('attmanual.finalised',finalised::text,true); perform set_config('attmanual.foreign_session',foreign_session::text,true); perform set_config('attmanual.past_session',past_session::text,true);
 insert into auth.sessions(id,user_id) values(gen_random_uuid(),staff),(gen_random_uuid(),restricted),(gen_random_uuid(),owner_b);
 perform set_config('attmanual.past_o',past_o::text,true);
 perform set_config('attmanual.ia',ia::text,true); perform set_config('attmanual.ib',ib::text,true);
 perform set_config('attmanual.sa',sa::text,true); perform set_config('attmanual.sa2',sa2::text,true); perform set_config('attmanual.sb',sb::text,true);
 perform set_config('attmanual.oa',oa::text,true); perform set_config('attmanual.oa2',oa2::text,true); perform set_config('attmanual.oa3',oa3::text,true); perform set_config('attmanual.ob',ob::text,true); perform set_config('attmanual.oz',oz::text,true);
 perform set_config('attmanual.ma',ma::text,true); perform set_config('attmanual.ms',ms::text,true);
 perform set_config('attmanual.staff',staff::text,true); perform set_config('attmanual.restricted',restricted::text,true); perform set_config('attmanual.ownerb',owner_b::text,true);
 perform set_config('attmanual.ss',(select id::text from auth.sessions where user_id=staff limit 1),true);
 perform set_config('attmanual.rs',(select id::text from auth.sessions where user_id=restricted limit 1),true);
 perform set_config('attmanual.bs',(select id::text from auth.sessions where user_id=owner_b limit 1),true);
end $$;
-- Add a current-day session and paid coverage for two distinct students.
do $$
declare ia uuid:=current_setting('attmanual.ia')::uuid; ca uuid:=current_setting('attmanual.class')::uuid;
 ma uuid:=current_setting('attmanual.ma')::uuid; sa uuid:=current_setting('attmanual.sa')::uuid;
 sa2 uuid:=current_setting('attmanual.sa2')::uuid;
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
 perform set_config('attmanual.today_session',sid::text,true);
 perform set_config('attmanual.today_o1',o1::text,true);
 perform set_config('attmanual.today_o2',o2::text,true);
end $$;
-- A current-day enrolment with no generated fee and a separate zero-fee roster.
do $$
declare ia uuid:=current_setting('attmanual.ia')::uuid; ca uuid:=current_setting('attmanual.class')::uuid;
 ma uuid:=current_setting('attmanual.ma')::uuid; s3 uuid; cz uuid; sid uuid;
 today date:=(clock_timestamp() at time zone 'Asia/Colombo')::date;
 m date:=date_trunc('month',today)::date; n date:=(m+interval '1 month')::date;
begin
 insert into public.students(institute_id,student_code,full_name) values(ia,'ALLOC-A3','Synthetic Unbilled') returning id into s3;
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,s3,ca,today,n,ma);
 select id into cz from public.classes where institute_id=ia and class_code='ALLOC-Z';
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,current_setting('attmanual.sa')::uuid,cz,n,(n+interval '1 month')::date,ma);
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ia,cz,n+1,((n+1)+time '08:00') at time zone 'Asia/Colombo',((n+1)+time '09:00') at time zone 'Asia/Colombo','Zero fee room') returning id into sid;
 perform set_config('attmanual.s3',s3::text,true); perform set_config('attmanual.cz',cz::text,true); perform set_config('attmanual.zero_session',sid::text,true);
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('attmanual.ia')::uuid; ib uuid:=current_setting('attmanual.ib')::uuid;
 ca uuid:=current_setting('attmanual.class')::uuid; ca2 uuid:=current_setting('attmanual.class2')::uuid;
 sa uuid:=current_setting('attmanual.sa')::uuid; sa2 uuid:=current_setting('attmanual.sa2')::uuid; s3 uuid:=current_setting('attmanual.s3')::uuid;
 sid uuid:=current_setting('attmanual.today_session')::uuid; o1 uuid:=current_setting('attmanual.today_o1')::uuid; o2 uuid:=current_setting('attmanual.today_o2')::uuid;
 r jsonb; p jsonb; first_row jsonb; second_row jsonb; token text; other_token text;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 r:=public.record_manual_attendance(ia,ca,sid,sa,'CARD_NOT_AVAILABLE');
 if r is distinct from jsonb_build_object('status','PAYMENT_REQUIRED','valid',false,'binding',false,'recorded',false,'created',false,'attendance',null) then raise exception 'Unpaid roster check-in accepted'; end if;
 r:=public.record_manual_attendance(ia,ca,sid,s3,'CARD_NOT_ISSUED');
 if r->>'status'<>'PAYMENT_REQUIRED' then raise exception 'Ungenerated obligation accepted'; end if;
 r:=public.record_manual_attendance(ia,current_setting('attmanual.cz')::uuid,current_setting('attmanual.zero_session')::uuid,sa,'CARD_NOT_ISSUED');
 if r->>'status'<>'PAYMENT_REQUIRED' then raise exception 'Zero-fee entitlement enabled'; end if;
 r:=public.record_manual_attendance(ia,ca2,sid,sa,'CARD_NOT_AVAILABLE');
 if r->>'status'<>'INVALID_SESSION' then raise exception 'Mismatched session accepted'; end if;
 r:=public.record_manual_attendance(ia,ca,sid,current_setting('attmanual.sb')::uuid,'CARD_NOT_AVAILABLE');
 if r->>'status'<>'STUDENT_NOT_FOUND' then raise exception 'Foreign student exposed'; end if;
 r:=public.record_manual_attendance(ia,ca,current_setting('attmanual.cancelled')::uuid,sa,'CARD_NOT_AVAILABLE');
 if r->>'status'<>'SESSION_NOT_OPEN' then raise exception 'Cancelled session accepted'; end if;
 r:=public.record_manual_attendance(ia,ca,current_setting('attmanual.finalised')::uuid,sa,'CARD_NOT_AVAILABLE');
 if r->>'status'<>'SESSION_NOT_OPEN' then raise exception 'Finalised session accepted'; end if;
 r:=public.record_manual_attendance(ia,ca,current_setting('attmanual.session')::uuid,sa2,'CARD_NOT_AVAILABLE');
 if r->>'status'<>'ENROLMENT_INACTIVE' then raise exception 'Unenrolled student accepted'; end if;
 begin perform public.record_manual_attendance(ia,ca,sid,sa,'OVERRIDE'); raise exception 'Unsupported reason accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.record_manual_attendance(ib,ca,sid,sa,'CARD_NOT_AVAILABLE'); raise exception 'Foreign institute accepted'; exception when insufficient_privilege then null; end;
 p:=public.record_cash_payment(ia,sa,array[o1,current_setting('attmanual.oa')::uuid],gen_random_uuid(),3200);
 if p->>'status'<>'CREATED' then raise exception 'Payment fixture failed'; end if;
 p:=public.record_cash_payment(ia,sa2,array[o2],gen_random_uuid(),2000);
 if p->>'status'<>'CREATED' then raise exception 'Second payment fixture failed'; end if;
 r:=public.record_manual_attendance(ia,ca,current_setting('attmanual.session')::uuid,sa,'CARD_NOT_ISSUED');
 if r->>'status'<>'CHECK_IN_NOT_OPEN' then raise exception 'Future check-in accepted'; end if;
 r:=public.record_manual_attendance(ia,ca,current_setting('attmanual.uncovered')::uuid,sa,'CARD_NOT_ISSUED');
 if r->>'status'<>'OUTSIDE_COVERAGE' then raise exception 'Uncovered date accepted'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('attmanual.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attmanual.staff'),'role','authenticated','session_id',current_setting('attmanual.ss'),'is_anonymous',false)::text,true);
 begin perform public.record_manual_attendance(ia,ca,sid,sa,'CARD_NOT_ISSUED'); raise exception 'Payment-only staff accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('attmanual.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attmanual.restricted'),'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.record_manual_attendance(ia,ca,sid,sa,'CARD_NOT_ISSUED'); raise exception 'Invalid session accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attmanual.restricted'),'role','authenticated','session_id',current_setting('attmanual.rs'),'is_anonymous',false)::text,true);
 r:=public.record_manual_attendance(ia,ca,sid,sa,'CARD_NOT_ISSUED'); first_row:=r->'attendance';
 if r->>'status'<>'RECORDED' or r->'created' is distinct from 'true'::jsonb or r->'recorded' is distinct from 'true'::jsonb or r->'valid' is distinct from 'true'::jsonb
 or first_row->>'method'<>'MANUAL_ROSTER' or first_row->>'status'<>'PRESENT' or first_row->'card_id' is distinct from 'null'::jsonb
 or (first_row->>'obligation_id')::uuid<>o1 or (first_row->>'student_id')::uuid<>sa or (first_row->>'session_id')::uuid<>sid
 or (first_row->>'recorded_at')::timestamptz>clock_timestamp() or first_row?'qr_token' or first_row?'token_digest' then raise exception 'Manual attendance incorrect'; end if;
 perform set_config('attmanual.first',first_row::text,true);
 r:=public.record_manual_attendance(ia,ca,sid,sa,'CARD_UNREADABLE');
 if r->>'status'<>'ALREADY_MARKED' or r->'created' is distinct from 'false'::jsonb or r->'attendance' is distinct from first_row then raise exception 'Manual retry changed original'; end if;
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 p:=public.issue_class_card(ia,o1); token:=p->>'qr_token';
 r:=public.record_card_attendance(ia,ca,sid,token,'QR_SCAN');
 if r->>'status'<>'ALREADY_MARKED' or r->'attendance' is distinct from first_row then raise exception 'QR after manual duplicated attendance'; end if;
 p:=public.issue_class_card(ia,o2); other_token:=p->>'qr_token';
 r:=public.record_card_attendance(ia,ca,sid,other_token,'QR_SCAN'); second_row:=r->'attendance';
 if r->>'status'<>'RECORDED' or second_row->>'method'<>'QR_SCAN' then raise exception 'QR fixture failed'; end if;
 r:=public.record_manual_attendance(ia,ca,sid,sa2,'CARD_NOT_AVAILABLE');
 if r->>'status'<>'ALREADY_MARKED' or r->'attendance' is distinct from second_row then raise exception 'Manual after QR changed original'; end if;
 p:=public.change_class_card(ia,(second_row->>'card_id')::uuid,'REVOKE','COMPROMISED');
 r:=public.record_card_attendance(ia,ca,sid,other_token,'QR_SCAN');
 if r->>'status'<>'REVOKED' then raise exception 'Revoked token accepted'; end if;
 r:=public.record_manual_attendance(ia,ca,sid,sa2,'CARD_NOT_AVAILABLE');
 if r->>'status'<>'ALREADY_MARKED' or r->'attendance' is distinct from second_row then raise exception 'Manual recovery of existing paid attendance failed'; end if;
 r:=public.get_session_attendance_register(ia,ca,sid);
 if (r->'summary'->>'present_count')::int<>2 or (r->'summary'->>'not_marked_count')::int<>1
 or r->'items'->0->>'method'<>'MANUAL_ROSTER' or r->'items'->0->'card_id' is distinct from 'null'::jsonb
 or r->'items'->1->>'method'<>'QR_SCAN' or r->'items'->2->>'payment_status'<>'NOT_GENERATED' then raise exception 'Manual register projection mismatch'; end if;
end $$;
reset role;
delete from public.membership_permissions where institute_id=current_setting('attmanual.ia')::uuid and permission_code='ATTENDANCE_RECORD';
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub',current_setting('attmanual.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attmanual.restricted'),'role','authenticated','session_id',current_setting('attmanual.rs'),'is_anonymous',false)::text,true);
 begin perform public.record_manual_attendance(current_setting('attmanual.ia')::uuid,current_setting('attmanual.class')::uuid,current_setting('attmanual.today_session')::uuid,current_setting('attmanual.sa')::uuid,'CARD_NOT_AVAILABLE'); raise exception 'Revoked permission accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
set constraints all immediate;
do $$ begin
 if (select count(*) from app_private.attendance_records)<>2 or (select count(*) from public.payment_transactions)<>2 or (select count(*) from public.payment_allocations)<>3 or (select sum(amount) from public.payment_transactions)<>5200 or (select count(*) from app_private.class_card_tokens)<>2 or (select count(*) from public.audit_events)<>7 then raise exception 'Unexpected manual attendance totals'; end if;
 if (select count(*) from public.audit_events e join app_private.attendance_records a on a.institute_id=e.institute_id and a.id=e.entity_id where e.action='RECORD_MANUAL_ATTENDANCE' and a.method='MANUAL_ROSTER' and e.actor_membership_id=a.recorded_by_membership_id and e.after_data=to_jsonb(a)||jsonb_build_object('manual_reason','CARD_NOT_ISSUED'))<>1 or (select count(*) from public.audit_events where action='RECORD_MANUAL_ATTENDANCE')<>1 then raise exception 'Manual audit mismatch'; end if;
 if (select count(*) from public.audit_events e join app_private.attendance_records a on a.institute_id=e.institute_id and a.id=e.entity_id where e.action='RECORD_CARD_ATTENDANCE' and e.after_data=to_jsonb(a))<>1 then raise exception 'Original QR audit shape changed'; end if;
 if not has_function_privilege('authenticated','public.record_manual_attendance(uuid,uuid,uuid,uuid,text)','EXECUTE') or has_function_privilege('anon','public.record_manual_attendance(uuid,uuid,uuid,uuid,text)','EXECUTE') or has_function_privilege('anon','app_private.record_manual_attendance(uuid,uuid,uuid,uuid,text)','EXECUTE') or has_table_privilege('authenticated','app_private.attendance_records','SELECT,INSERT,UPDATE,DELETE') or (select prosecdef from pg_proc where oid='public.record_manual_attendance(uuid,uuid,uuid,uuid,text)'::regprocedure) then raise exception 'Unexpected manual attendance privileges'; end if;
end $$;
select 'ATT-03.2 manual attendance assertions completed' as test_result;
rollback;
