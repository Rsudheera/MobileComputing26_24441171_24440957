-- ATT-02.1 rollback-only attendance foundation tests.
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
 perform set_config('attbase.class',ca::text,true); perform set_config('attbase.class2',ca2::text,true); perform set_config('attbase.foreign_class',cb::text,true);
 perform set_config('attbase.session',sess::text,true); perform set_config('attbase.session2',sess2::text,true);
 perform set_config('attbase.uncovered',wrong_date::text,true); perform set_config('attbase.next_period',next_period::text,true);
 perform set_config('attbase.cancelled',cancelled::text,true); perform set_config('attbase.rescheduled',rescheduled::text,true);
 perform set_config('attbase.finalised',finalised::text,true); perform set_config('attbase.foreign_session',foreign_session::text,true); perform set_config('attbase.past_session',past_session::text,true);
 insert into auth.sessions(id,user_id) values(gen_random_uuid(),staff),(gen_random_uuid(),restricted),(gen_random_uuid(),owner_b);
 perform set_config('attbase.past_o',past_o::text,true);
 perform set_config('attbase.ia',ia::text,true); perform set_config('attbase.ib',ib::text,true);
 perform set_config('attbase.sa',sa::text,true); perform set_config('attbase.sa2',sa2::text,true); perform set_config('attbase.sb',sb::text,true);
 perform set_config('attbase.oa',oa::text,true); perform set_config('attbase.oa2',oa2::text,true); perform set_config('attbase.oa3',oa3::text,true); perform set_config('attbase.ob',ob::text,true); perform set_config('attbase.oz',oz::text,true);
 perform set_config('attbase.ma',ma::text,true); perform set_config('attbase.ms',ms::text,true);
 perform set_config('attbase.staff',staff::text,true); perform set_config('attbase.restricted',restricted::text,true); perform set_config('attbase.ownerb',owner_b::text,true);
 perform set_config('attbase.ss',(select id::text from auth.sessions where user_id=staff limit 1),true);
 perform set_config('attbase.rs',(select id::text from auth.sessions where user_id=restricted limit 1),true);
 perform set_config('attbase.bs',(select id::text from auth.sessions where user_id=owner_b limit 1),true);
end $$;
-- Create real settled obligations and cards through the authenticated RPCs.
set local role authenticated;
do $$
declare ia uuid:=current_setting('attbase.ia')::uuid; sa uuid:=current_setting('attbase.sa')::uuid;
 oa uuid:=current_setting('attbase.oa')::uuid; oa2 uuid:=current_setting('attbase.oa2')::uuid; p jsonb;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 p:=public.record_cash_payment(ia,sa,array[oa,oa2],gen_random_uuid(),3200);
 if p->>'status'<>'CREATED' then raise exception 'Fixture payment failed'; end if;
 p:=public.issue_class_card(ia,oa);
 if p->>'status'<>'CREATED' then raise exception 'Fixture card failed'; end if;
 perform set_config('attbase.card',p->>'card_id',true);
 p:=public.issue_class_card(ia,oa2);
 if p->>'status'<>'CREATED' then raise exception 'Second fixture card failed'; end if;
 perform set_config('attbase.card2',p->>'card_id',true);
 begin perform 1 from app_private.attendance_records; raise exception 'Private attendance read allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$
declare ia uuid:=current_setting('attbase.ia')::uuid; ib uuid:=current_setting('attbase.ib')::uuid;
 ca uuid:=current_setting('attbase.class')::uuid; ca2 uuid:=current_setting('attbase.class2')::uuid;
 sa uuid:=current_setting('attbase.sa')::uuid; sa2 uuid:=current_setting('attbase.sa2')::uuid;
 oa uuid:=current_setting('attbase.oa')::uuid; oa2 uuid:=current_setting('attbase.oa2')::uuid;
 sess uuid:=current_setting('attbase.session')::uuid; sess2 uuid:=current_setting('attbase.session2')::uuid;
 ma uuid:=current_setting('attbase.ma')::uuid; ms uuid:=current_setting('attbase.ms')::uuid;
 mr uuid; e uuid; e2 uuid; card uuid:=current_setting('attbase.card')::uuid; card2 uuid:=current_setting('attbase.card2')::uuid;
 rid uuid; stamped timestamptz; d text;
begin
 select id into mr from public.institute_memberships where institute_id=ia and user_id=current_setting('attbase.restricted')::uuid;
 select id into e from public.enrolments where institute_id=ia and student_id=sa and class_id=ca;
 select id into e2 from public.enrolments where institute_id=ia and student_id=sa and class_id=ca2;
 -- Privileged insert proves storage invariants only, not public check-in timing.
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,obligation_id,card_id,method,recorded_by_membership_id,recorded_at)
 values(ia,ca,sess,sa,e,oa,card,'QR_SCAN',ma,'2000-01-01T00:00:00Z') returning id,recorded_at into rid,stamped;
 if stamped<'2020-01-01T00:00:00Z'::timestamptz or stamped>clock_timestamp() then raise exception 'Timestamp was not server assigned'; end if;
 begin
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,obligation_id,card_id,method,recorded_by_membership_id)
 values(ia,ca,sess,sa,e,oa,card,'TOKEN_INPUT',mr);
 raise exception 'Duplicate attendance allowed';
 exception when unique_violation then null; end;
 begin
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,obligation_id,card_id,method,recorded_by_membership_id)
 values(ia,ca2,sess2,sa,e2,oa2,card2,'QR_SCAN',ms);
 raise exception 'Payment-only staff allowed';
 exception when insufficient_privilege then null; end;
 begin
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,obligation_id,card_id,method,recorded_by_membership_id)
 values(ia,ca2,sess2,sa,e,oa2,card2,'QR_SCAN',ma);
 raise exception 'Wrong enrolment allowed';
 exception when check_violation then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'ATTENDANCE_ENROLMENT_INACTIVE' then raise; end if; end;
 begin
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,obligation_id,card_id,method,recorded_by_membership_id)
 values(ia,ca2,sess2,sa,e2,oa,card,'QR_SCAN',ma);
 raise exception 'Wrong obligation allowed';
 exception when check_violation then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'ATTENDANCE_OUTSIDE_COVERAGE' then raise; end if; end;
 begin
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,obligation_id,card_id,method,recorded_by_membership_id)
 values(ia,ca2,sess2,sa,e2,oa2,card,'QR_SCAN',ma);
 raise exception 'Wrong card allowed';
 exception when check_violation then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'ATTENDANCE_CARD_INACTIVE' then raise; end if; end;
 begin
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,obligation_id,card_id,method,recorded_by_membership_id)
 values(ia,ca,current_setting('attbase.uncovered')::uuid,sa,e,oa,card,'QR_SCAN',ma);
 raise exception 'Uncovered date allowed';
 exception when check_violation then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'ATTENDANCE_OUTSIDE_COVERAGE' then raise; end if; end;
 begin
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,obligation_id,card_id,method,recorded_by_membership_id)
 values(ia,ca,current_setting('attbase.cancelled')::uuid,sa,e,oa,card,'QR_SCAN',ma);
 raise exception 'Cancelled session allowed';
 exception when check_violation then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'ATTENDANCE_SESSION_NOT_OPEN' then raise; end if; end;
 begin
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,obligation_id,card_id,method,recorded_by_membership_id)
 values(ia,ca,current_setting('attbase.finalised')::uuid,sa,e,oa,card,'QR_SCAN',ma);
 raise exception 'Finalised session allowed';
 exception when check_violation then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'ATTENDANCE_SESSION_NOT_OPEN' then raise; end if; end;
 begin
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,obligation_id,card_id,method,recorded_by_membership_id)
 values(ib,ca,sess,sa,e,oa,card,'QR_SCAN',ma);
 raise exception 'Foreign membership allowed';
 exception when insufficient_privilege then null; end;
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,obligation_id,card_id,method,recorded_by_membership_id)
 values(ia,ca2,sess2,sa,e2,oa2,card2,'TOKEN_INPUT',mr);
 begin
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,obligation_id,card_id,status,method,recorded_by_membership_id)
 values(ia,ca2,sess2,sa,e2,oa2,card2,'ABSENT','TOKEN_INPUT',mr);
 raise exception 'Absent recording enabled prematurely';
 exception when check_violation then null; end;
 begin update app_private.attendance_records set method='TOKEN_INPUT' where id=rid; raise exception 'Attendance update allowed'; exception when object_not_in_prerequisite_state then null; end;
 begin delete from app_private.attendance_records where id=rid; raise exception 'Attendance delete allowed'; exception when object_not_in_prerequisite_state then null; end;
 begin truncate app_private.attendance_records; raise exception 'Attendance truncate allowed'; exception when object_not_in_prerequisite_state then null; end;
 begin update public.sessions set status='CANCELLED' where id=sess; raise exception 'Attended session cancelled'; exception when object_not_in_prerequisite_state then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'SESSION_HAS_ATTENDANCE' then raise; end if; end;
 begin update public.sessions set status='RESCHEDULED' where id=sess; raise exception 'Attended session rescheduled'; exception when object_not_in_prerequisite_state then null; end;
 perform set_config('attbase.record',rid::text,true);
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('attbase.ia')::uuid; card uuid:=current_setting('attbase.card')::uuid; p jsonb;
begin
 p:=public.change_class_card(ia,card,'REPLACE','LOST');
 if p->>'status'<>'REPLACED' then raise exception 'Replacement failed'; end if;
 p:=public.change_class_card(ia,(p->>'card_id')::uuid,'REVOKE','COMPROMISED');
 if p->>'status'<>'REVOKED' then raise exception 'Revocation failed'; end if;
end $$;
reset role;
set constraints all immediate;
do $$ begin
 if not exists(select 1 from app_private.attendance_records a join app_private.class_card_tokens c on c.institute_id=a.institute_id and c.id=a.card_id
 where a.id=current_setting('attbase.record')::uuid and a.card_id=current_setting('attbase.card')::uuid and a.status='PRESENT' and c.lifecycle_status='REPLACED') then raise exception 'Historical card attendance lost'; end if;
 if (select count(*) from app_private.attendance_records)<>2 or (select count(*) from public.payment_transactions)<>1 or (select count(*) from public.payment_allocations)<>2 or (select sum(amount) from public.payment_transactions)<>3200 or (select count(*) from app_private.class_card_tokens)<>3 or (select count(*) from public.audit_events)<>5 then raise exception 'Unexpected fixture totals'; end if;
 if not (select relrowsecurity from pg_class where oid='app_private.attendance_records'::regclass) or has_table_privilege('authenticated','app_private.attendance_records','SELECT,INSERT,UPDATE,DELETE,TRUNCATE') or has_table_privilege('anon','app_private.attendance_records','SELECT,INSERT,UPDATE,DELETE,TRUNCATE') or has_function_privilege('authenticated','app_private.guard_attendance_insert()','EXECUTE') or has_function_privilege('anon','app_private.guard_attended_session_change()','EXECUTE') then raise exception 'Unexpected attendance privileges'; end if;
end $$;
select 'ATT-02.1 attendance storage assertions completed' as test_result;
rollback;
