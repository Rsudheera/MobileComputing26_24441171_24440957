-- CARD-03.1 rollback-only selected-session eligibility tests.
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
 perform set_config('scan.class',ca::text,true); perform set_config('scan.class2',ca2::text,true); perform set_config('scan.foreign_class',cb::text,true);
 perform set_config('scan.session',sess::text,true); perform set_config('scan.session2',sess2::text,true);
 perform set_config('scan.uncovered',wrong_date::text,true); perform set_config('scan.next_period',next_period::text,true);
 perform set_config('scan.cancelled',cancelled::text,true); perform set_config('scan.rescheduled',rescheduled::text,true);
 perform set_config('scan.finalised',finalised::text,true); perform set_config('scan.foreign_session',foreign_session::text,true); perform set_config('scan.past_session',past_session::text,true);
 insert into auth.sessions(id,user_id) values(gen_random_uuid(),staff),(gen_random_uuid(),restricted),(gen_random_uuid(),owner_b);
 perform set_config('scan.past_o',past_o::text,true);
 perform set_config('scan.ia',ia::text,true); perform set_config('scan.ib',ib::text,true);
 perform set_config('scan.sa',sa::text,true); perform set_config('scan.sa2',sa2::text,true); perform set_config('scan.sb',sb::text,true);
 perform set_config('scan.oa',oa::text,true); perform set_config('scan.oa2',oa2::text,true); perform set_config('scan.oa3',oa3::text,true); perform set_config('scan.ob',ob::text,true); perform set_config('scan.oz',oz::text,true);
 perform set_config('scan.ma',ma::text,true); perform set_config('scan.ms',ms::text,true);
 perform set_config('scan.staff',staff::text,true); perform set_config('scan.restricted',restricted::text,true); perform set_config('scan.ownerb',owner_b::text,true);
 perform set_config('scan.ss',(select id::text from auth.sessions where user_id=staff limit 1),true);
 perform set_config('scan.rs',(select id::text from auth.sessions where user_id=restricted limit 1),true);
 perform set_config('scan.bs',(select id::text from auth.sessions where user_id=owner_b limit 1),true);
end $$;
create function pg_temp.expect_scan(i uuid,c uuid,s uuid,t text,expected text) returns void language plpgsql as $$
declare r jsonb;
begin
 r:=public.validate_class_card(i,c,s,t);
 if r is distinct from jsonb_build_object('status',expected,'valid',false,'binding',false) then
 raise exception 'Expected scan rejection %, got %',expected,r->>'status'; end if;
end $$;
grant execute on function pg_temp.expect_scan(uuid,uuid,uuid,text,text) to authenticated;
set local role authenticated;
do $$
declare ia uuid:=current_setting('scan.ia')::uuid; ib uuid:=current_setting('scan.ib')::uuid;
 ca uuid:=current_setting('scan.class')::uuid; ca2 uuid:=current_setting('scan.class2')::uuid; cb uuid:=current_setting('scan.foreign_class')::uuid;
 sess uuid:=current_setting('scan.session')::uuid; sess2 uuid:=current_setting('scan.session2')::uuid;
 sa uuid:=current_setting('scan.sa')::uuid; sa2 uuid:=current_setting('scan.sa2')::uuid;
 oa uuid:=current_setting('scan.oa')::uuid; oa2 uuid:=current_setting('scan.oa2')::uuid;
 token text; replaced text; other_token text; r jsonb; p jsonb; old_card uuid; new_card uuid;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 p:=public.record_cash_payment(ia,sa,array[oa,oa2],gen_random_uuid(),3200);
 if p->>'status'<>'CREATED' then raise exception 'Fixture payment failed'; end if;
 p:=public.issue_class_card(ia,oa); token:=p->>'qr_token'; old_card:=(p->>'card_id')::uuid;
 p:=public.issue_class_card(ia,oa2); other_token:=p->>'qr_token';
 r:=public.validate_class_card(ia,ca,sess,token);
 if r->>'status'<>'VALID' or r->'valid' is distinct from 'true'::jsonb or r->'binding' is distinct from 'false'::jsonb
 or (r->>'card_id')::uuid<>old_card or (r->>'student_id')::uuid<>sa or (r->>'session_id')::uuid<>sess
 or (r->>'class_id')::uuid<>ca or (r->>'obligation_id')::uuid<>oa or r->>'enrolment_id' is null
 or r->>'student_code'<>'ALLOC-A' or r->>'student_name'<>'Synthetic A' or r->'session_is_today' is distinct from 'false'::jsonb
 or r?'qr_token' or r?'token_digest' then raise exception 'Valid scan metadata mismatch'; end if;
 perform pg_temp.expect_scan(ia,ca,sess,null,'INVALID_TOKEN');
 perform pg_temp.expect_scan(ia,ca,sess,repeat('a',65),'INVALID_TOKEN');
 perform pg_temp.expect_scan(ia,ca,sess,repeat('z',64),'INVALID_TOKEN');
 perform pg_temp.expect_scan(ia,ca,sess,repeat('0',64),'UNKNOWN_CARD');
 perform pg_temp.expect_scan(ia,ca,sess2,token,'INVALID_SESSION');
 perform pg_temp.expect_scan(ia,ca,gen_random_uuid(),token,'INVALID_SESSION');
 perform pg_temp.expect_scan(ia,ca2,sess2,token,'WRONG_CLASS');
 perform pg_temp.expect_scan(ia,ca,sess,other_token,'WRONG_CLASS');
 perform pg_temp.expect_scan(ia,ca,current_setting('scan.uncovered')::uuid,token,'OUTSIDE_COVERAGE');
 perform pg_temp.expect_scan(ia,ca,current_setting('scan.next_period')::uuid,token,'OUTSIDE_COVERAGE');
 perform pg_temp.expect_scan(ia,ca,current_setting('scan.cancelled')::uuid,token,'SESSION_NOT_OPEN');
 perform pg_temp.expect_scan(ia,ca,current_setting('scan.rescheduled')::uuid,token,'SESSION_NOT_OPEN');
 perform pg_temp.expect_scan(ia,ca,current_setting('scan.finalised')::uuid,token,'SESSION_NOT_OPEN');
 perform pg_temp.expect_scan(ia,ca,current_setting('scan.foreign_session')::uuid,token,'INVALID_SESSION');
 begin perform public.validate_class_card(ib,cb,current_setting('scan.foreign_session')::uuid,token); raise exception 'Foreign institute auth allowed'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('scan.ownerb'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('scan.ownerb'),'role','authenticated','session_id',current_setting('scan.bs'),'is_anonymous',false)::text,true);
 perform pg_temp.expect_scan(ib,cb,current_setting('scan.foreign_session')::uuid,token,'WRONG_INSTITUTE');
 perform set_config('request.jwt.claim.sub',current_setting('scan.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('scan.staff'),'role','authenticated','session_id',current_setting('scan.ss'),'is_anonymous',false)::text,true);
 begin perform public.validate_class_card(ia,ca,sess,token); raise exception 'Payment-only staff scanned'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('scan.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('scan.restricted'),'role','authenticated','session_id',current_setting('scan.rs'),'is_anonymous',false)::text,true);
 r:=public.validate_class_card(ia,ca,sess,token);
 if r->>'status'<>'VALID' then raise exception 'Attendance-only staff denied'; end if;
 begin perform public.issue_class_card(ia,oa); raise exception 'Attendance-only staff issued card'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('scan.restricted'),'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.validate_class_card(ia,ca,sess,token); raise exception 'Invalid session scanned'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 p:=public.change_class_card(ia,old_card,'REPLACE','LOST'); replaced:=p->>'qr_token'; new_card:=(p->>'card_id')::uuid;
 perform pg_temp.expect_scan(ia,ca,sess,token,'REPLACED');
 r:=public.validate_class_card(ia,ca,sess,replaced);
 if r->>'status'<>'VALID' or (r->>'card_id')::uuid<>new_card or (r->>'card_version')::int<>2 then raise exception 'Replacement not valid'; end if;
 perform public.change_class_card(ia,new_card,'REVOKE','COMPROMISED');
 perform pg_temp.expect_scan(ia,ca,sess,replaced,'REVOKED');
 -- Store only an ephemeral token in the rollback CI transaction for coverage
 -- checks below. Never print raw values, persist to hosted storage or audit.
 perform set_config('scan.test_token',other_token,true);
 p:=public.record_cash_payment(ia,sa2,array[current_setting('scan.past_o')::uuid],gen_random_uuid(),2000);
 if p->>'status'<>'CREATED' then raise exception 'Historical payment fixture failed'; end if;
 begin perform app_private.evaluate_class_card(ia,ca,sess,token); raise exception 'Internal evaluator exposed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$
declare t text:=app_private.generate_class_card_token(); ia uuid:=current_setting('scan.ia')::uuid; ma uuid:=current_setting('scan.ma')::uuid;
begin
 insert into app_private.class_card_tokens(institute_id,obligation_id,token_digest,issued_by_membership_id)
 values(ia,current_setting('scan.past_o')::uuid,app_private.class_card_token_digest(t),ma);
 perform set_config('scan.past_token',t,true);
 -- End coverage for the still-active class-2 card without altering payment.
 update public.enrolments set end_date=start_date,status='WITHDRAWN' where institute_id=ia and class_id=current_setting('scan.class2')::uuid and student_id=current_setting('scan.sa')::uuid;
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('scan.ia')::uuid; c uuid:=current_setting('scan.class2')::uuid; s uuid:=current_setting('scan.session2')::uuid; t text:=current_setting('scan.test_token');
begin
 perform pg_temp.expect_scan(ia,c,s,t,'ENROLMENT_INACTIVE');
 perform pg_temp.expect_scan(ia,current_setting('scan.class')::uuid,current_setting('scan.past_session')::uuid,current_setting('scan.past_token'),'EXPIRED');
end $$;
reset role;
-- End remaining enrolment so archive guard allows the student archive.
update public.enrolments set end_date=start_date,status='WITHDRAWN' where institute_id=current_setting('scan.ia')::uuid and student_id=current_setting('scan.sa')::uuid and status='ACTIVE';
update public.students set active=false where id=current_setting('scan.sa')::uuid;
set local role authenticated;
do $$ begin
 perform pg_temp.expect_scan(current_setting('scan.ia')::uuid,current_setting('scan.class2')::uuid,current_setting('scan.session2')::uuid,current_setting('scan.test_token'),'STUDENT_INACTIVE');
end $$;
reset role;
delete from public.membership_permissions where institute_id=current_setting('scan.ia')::uuid and permission_code='ATTENDANCE_RECORD';
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub',current_setting('scan.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('scan.restricted'),'role','authenticated','session_id',current_setting('scan.rs'),'is_anonymous',false)::text,true);
 begin perform public.validate_class_card(current_setting('scan.ia')::uuid,current_setting('scan.class2')::uuid,current_setting('scan.session2')::uuid,current_setting('scan.test_token')); raise exception 'Revoked permission scanned'; exception when insufficient_privilege then null; end;
end $$;
reset role;
set constraints all immediate;
do $$ begin
 if (select count(*) from public.payment_transactions)<>2 or (select count(*) from public.payment_allocations)<>3 or (select sum(amount) from public.payment_transactions)<>5200 or (select count(*) from app_private.class_card_tokens)<>4 or (select count(*) from public.audit_events)<>6 then raise exception 'Unexpected writes during validation'; end if;
 if has_function_privilege('anon','public.validate_class_card(uuid,uuid,uuid,text)','EXECUTE') or has_function_privilege('anon','app_private.validate_class_card(uuid,uuid,uuid,text)','EXECUTE') or not has_function_privilege('authenticated','public.validate_class_card(uuid,uuid,uuid,text)','EXECUTE') or has_function_privilege('authenticated','app_private.evaluate_class_card(uuid,uuid,uuid,text)','EXECUTE') or (select prosecdef from pg_proc where oid='public.validate_class_card(uuid,uuid,uuid,text)'::regprocedure) then raise exception 'Unexpected validation privileges'; end if;
end $$;
select 'CARD-03.1 selected session validation assertions completed' as test_result;
rollback;
