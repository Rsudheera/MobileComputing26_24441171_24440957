-- ATT-02.2 rollback-only atomic card attendance API tests.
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
 perform set_config('attapi.class',ca::text,true); perform set_config('attapi.class2',ca2::text,true); perform set_config('attapi.foreign_class',cb::text,true);
 perform set_config('attapi.session',sess::text,true); perform set_config('attapi.session2',sess2::text,true);
 perform set_config('attapi.uncovered',wrong_date::text,true); perform set_config('attapi.next_period',next_period::text,true);
 perform set_config('attapi.cancelled',cancelled::text,true); perform set_config('attapi.rescheduled',rescheduled::text,true);
 perform set_config('attapi.finalised',finalised::text,true); perform set_config('attapi.foreign_session',foreign_session::text,true); perform set_config('attapi.past_session',past_session::text,true);
 insert into auth.sessions(id,user_id) values(gen_random_uuid(),staff),(gen_random_uuid(),restricted),(gen_random_uuid(),owner_b);
 perform set_config('attapi.past_o',past_o::text,true);
 perform set_config('attapi.ia',ia::text,true); perform set_config('attapi.ib',ib::text,true);
 perform set_config('attapi.sa',sa::text,true); perform set_config('attapi.sa2',sa2::text,true); perform set_config('attapi.sb',sb::text,true);
 perform set_config('attapi.oa',oa::text,true); perform set_config('attapi.oa2',oa2::text,true); perform set_config('attapi.oa3',oa3::text,true); perform set_config('attapi.ob',ob::text,true); perform set_config('attapi.oz',oz::text,true);
 perform set_config('attapi.ma',ma::text,true); perform set_config('attapi.ms',ms::text,true);
 perform set_config('attapi.staff',staff::text,true); perform set_config('attapi.restricted',restricted::text,true); perform set_config('attapi.ownerb',owner_b::text,true);
 perform set_config('attapi.ss',(select id::text from auth.sessions where user_id=staff limit 1),true);
 perform set_config('attapi.rs',(select id::text from auth.sessions where user_id=restricted limit 1),true);
 perform set_config('attapi.bs',(select id::text from auth.sessions where user_id=owner_b limit 1),true);
end $$;
-- Add a current-day session and paid coverage for two distinct students.
do $$
declare ia uuid:=current_setting('attapi.ia')::uuid; ca uuid:=current_setting('attapi.class')::uuid;
 ma uuid:=current_setting('attapi.ma')::uuid; sa uuid:=current_setting('attapi.sa')::uuid;
 sa2 uuid:=current_setting('attapi.sa2')::uuid;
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
 perform set_config('attapi.today_session',sid::text,true);
 perform set_config('attapi.today_o1',o1::text,true);
 perform set_config('attapi.today_o2',o2::text,true);
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('attapi.ia')::uuid; ib uuid:=current_setting('attapi.ib')::uuid;
 ca uuid:=current_setting('attapi.class')::uuid; ca2 uuid:=current_setting('attapi.class2')::uuid;
 sa uuid:=current_setting('attapi.sa')::uuid; sa2 uuid:=current_setting('attapi.sa2')::uuid;
 o1 uuid:=current_setting('attapi.today_o1')::uuid; o2 uuid:=current_setting('attapi.today_o2')::uuid;
 sess uuid:=current_setting('attapi.today_session')::uuid;
 future_sess uuid:=current_setting('attapi.session')::uuid;
 future_o uuid:=current_setting('attapi.oa')::uuid;
 p jsonb; r jsonb; first_row jsonb; token text; second_token text; future_token text; new_token text; old_card uuid;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 p:=public.record_cash_payment(ia,sa,array[o1,future_o],gen_random_uuid(),3200);
 if p->>'status'<>'CREATED' then raise exception 'Fixture payment failed'; end if;
 p:=public.record_cash_payment(ia,sa2,array[o2],gen_random_uuid(),2000);
 if p->>'status'<>'CREATED' then raise exception 'Second fixture payment failed'; end if;
 p:=public.issue_class_card(ia,o1); token:=p->>'qr_token'; old_card:=(p->>'card_id')::uuid;
 p:=public.issue_class_card(ia,o2); second_token:=p->>'qr_token';
 p:=public.issue_class_card(ia,future_o); future_token:=p->>'qr_token';
 perform set_config('attapi.second_token',second_token,true);
 r:=public.record_card_attendance(ia,ca,future_sess,future_token,'QR_SCAN');
 if r->>'status'<>'CHECK_IN_NOT_OPEN' or r->'recorded' is distinct from 'false'::jsonb or r->'attendance' is distinct from 'null'::jsonb then raise exception 'Future check-in allowed'; end if;
 r:=public.record_card_attendance(ia,ca,sess,'malformed','QR_SCAN');
 if r->>'status'<>'INVALID_TOKEN' or r->'recorded' is distinct from 'false'::jsonb then raise exception 'Invalid token check-in allowed'; end if;
 r:=public.record_card_attendance(ia,ca,sess,repeat('0',64),'QR_SCAN');
 if r->>'status'<>'UNKNOWN_CARD' or r->'attendance' is distinct from 'null'::jsonb then raise exception 'Unknown token check-in allowed'; end if;
 r:=public.record_card_attendance(ia,ca2,sess,token,'QR_SCAN');
 if r->>'status'<>'INVALID_SESSION' then raise exception 'Wrong class/session check-in allowed'; end if;
 begin perform public.record_card_attendance(ia,ca,sess,token,'MANUAL'); raise exception 'Unsupported method accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.record_card_attendance(ib,ca,sess,token,'QR_SCAN'); raise exception 'Foreign institute accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('attapi.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attapi.staff'),'role','authenticated','session_id',current_setting('attapi.ss'),'is_anonymous',false)::text,true);
 begin perform public.record_card_attendance(ia,ca,sess,token,'QR_SCAN'); raise exception 'Payment-only staff accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('attapi.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attapi.restricted'),'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.record_card_attendance(ia,ca,sess,token,'QR_SCAN'); raise exception 'Invalid session accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attapi.restricted'),'role','authenticated','session_id',current_setting('attapi.rs'),'is_anonymous',false)::text,true);
 r:=public.record_card_attendance(ia,ca,sess,token,'QR_SCAN');
 first_row:=r->'attendance';
 if r->>'status'<>'RECORDED' or r->'valid' is distinct from 'true'::jsonb or r->'recorded' is distinct from 'true'::jsonb or r->'created' is distinct from 'true'::jsonb
 or first_row->>'status'<>'PRESENT' or first_row->>'method'<>'QR_SCAN'
 or (first_row->>'student_id')::uuid<>sa or (first_row->>'session_id')::uuid<>sess or (first_row->>'card_id')::uuid<>old_card
 or (first_row->>'recorded_at')::timestamptz>clock_timestamp() or (first_row->>'recorded_at')::timestamptz<now()-interval '1 second'
 or r->>'student_code'<>'ALLOC-A' or first_row?'qr_token' or first_row?'token_digest' then raise exception 'Recorded attendance incorrect'; end if;
 perform set_config('attapi.first',first_row::text,true);
 r:=public.record_card_attendance(ia,ca,sess,token,'TOKEN_INPUT');
 if r->>'status'<>'ALREADY_MARKED' or r->'created' is distinct from 'false'::jsonb or r->'attendance' is distinct from first_row then raise exception 'Duplicate changed attendance'; end if;
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 p:=public.change_class_card(ia,old_card,'REPLACE','LOST'); new_token:=p->>'qr_token';
 r:=public.record_card_attendance(ia,ca,sess,token,'QR_SCAN');
 if r->>'status'<>'REPLACED' or r->'recorded' is distinct from 'false'::jsonb then raise exception 'Replaced token accepted'; end if;
 r:=public.record_card_attendance(ia,ca,sess,new_token,'QR_SCAN');
 if r->>'status'<>'ALREADY_MARKED' or r->'attendance' is distinct from first_row then raise exception 'Replacement duplicated or changed attendance'; end if;
 p:=public.change_class_card(ia,(p->>'card_id')::uuid,'REVOKE','COMPROMISED');
 r:=public.record_card_attendance(ia,ca,sess,new_token,'QR_SCAN');
 if r->>'status'<>'REVOKED' or r->'attendance' is distinct from 'null'::jsonb then raise exception 'Revoked token accepted'; end if;
end $$;
reset role;
-- Inject audit failure only in the rollback test transaction. The insert
-- must be rolled back together with the failed audit.
alter table public.audit_events add constraint attapi_force_audit_failure check(action<>'RECORD_CARD_ATTENDANCE') not valid;
set local role authenticated;
do $$ begin
 begin
 perform public.record_card_attendance(current_setting('attapi.ia')::uuid,current_setting('attapi.class')::uuid,current_setting('attapi.today_session')::uuid,current_setting('attapi.second_token'),'TOKEN_INPUT');
 raise exception 'Forced audit failure did not roll back';
 exception when check_violation then null; end;
end $$;
reset role;
do $$ begin
 if (select count(*) from app_private.attendance_records)<>1 then raise exception 'Audit failure left attendance row'; end if;
end $$;
alter table public.audit_events drop constraint attapi_force_audit_failure;
set local role authenticated;
do $$
declare r jsonb;
begin
 r:=public.record_card_attendance(current_setting('attapi.ia')::uuid,current_setting('attapi.class')::uuid,current_setting('attapi.today_session')::uuid,current_setting('attapi.second_token'),'TOKEN_INPUT');
 if r->>'status'<>'RECORDED' or r->'attendance'->>'method'<>'TOKEN_INPUT' then raise exception 'Retry after audit failure failed'; end if;
 r:=public.record_card_attendance(current_setting('attapi.ia')::uuid,current_setting('attapi.class')::uuid,current_setting('attapi.today_session')::uuid,current_setting('attapi.second_token'),'QR_SCAN');
 if r->>'status'<>'ALREADY_MARKED' or r->'attendance'->>'method'<>'TOKEN_INPUT' then raise exception 'Retry changed recording method'; end if;
end $$;
reset role;
set constraints all immediate;
do $$ begin
 if (select count(*) from app_private.attendance_records)<>2 or (select count(*) from public.payment_transactions)<>2 or (select count(*) from public.payment_allocations)<>3 or (select sum(amount) from public.payment_transactions)<>5200 or (select count(*) from app_private.class_card_tokens)<>4 or (select count(*) from public.audit_events where action='RECORD_CARD_ATTENDANCE')<>2 or (select count(*) from public.audit_events)<>9 then raise exception 'Unexpected attendance or ledger reconciliation'; end if;
 if exists(select 1 from app_private.attendance_records a where (select count(*) from public.audit_events e where e.institute_id=a.institute_id and e.entity_id=a.id and e.action='RECORD_CARD_ATTENDANCE' and e.actor_membership_id=a.recorded_by_membership_id and e.after_data=to_jsonb(a))<>1) then raise exception 'Attendance audit reconciliation failed'; end if;
 if exists(select 1 from public.audit_events where action='RECORD_CARD_ATTENDANCE' and (after_data?'qr_token' or after_data?'token_digest')) then raise exception 'Token leaked to audit'; end if;
 if not has_function_privilege('authenticated','public.record_card_attendance(uuid,uuid,uuid,text,text)','EXECUTE') or has_function_privilege('anon','public.record_card_attendance(uuid,uuid,uuid,text,text)','EXECUTE') or has_function_privilege('anon','app_private.record_card_attendance(uuid,uuid,uuid,text,text)','EXECUTE') or has_table_privilege('authenticated','app_private.attendance_records','SELECT,INSERT,UPDATE,DELETE') or (select prosecdef from pg_proc where oid='public.record_card_attendance(uuid,uuid,uuid,text,text)'::regprocedure) then raise exception 'Unexpected privileges'; end if;
end $$;
select 'ATT-02.2 atomic attendance assertions completed' as test_result;
rollback;
