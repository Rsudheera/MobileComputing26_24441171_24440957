-- ATT-04.3 rollback-only correction regression; reuse reviewed closure fixture.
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
 perform set_config('attclose.class',ca::text,true); perform set_config('attclose.class2',ca2::text,true); perform set_config('attclose.foreign_class',cb::text,true);
 perform set_config('attclose.session',sess::text,true); perform set_config('attclose.session2',sess2::text,true);
 perform set_config('attclose.uncovered',wrong_date::text,true); perform set_config('attclose.next_period',next_period::text,true);
 perform set_config('attclose.cancelled',cancelled::text,true); perform set_config('attclose.rescheduled',rescheduled::text,true);
 perform set_config('attclose.finalised',finalised::text,true); perform set_config('attclose.foreign_session',foreign_session::text,true); perform set_config('attclose.past_session',past_session::text,true);
 insert into auth.sessions(id,user_id) values(gen_random_uuid(),staff),(gen_random_uuid(),restricted),(gen_random_uuid(),owner_b);
 perform set_config('attclose.past_o',past_o::text,true);
 perform set_config('attclose.ia',ia::text,true); perform set_config('attclose.ib',ib::text,true);
 perform set_config('attclose.sa',sa::text,true); perform set_config('attclose.sa2',sa2::text,true); perform set_config('attclose.sb',sb::text,true);
 perform set_config('attclose.oa',oa::text,true); perform set_config('attclose.oa2',oa2::text,true); perform set_config('attclose.oa3',oa3::text,true); perform set_config('attclose.ob',ob::text,true); perform set_config('attclose.oz',oz::text,true);
 perform set_config('attclose.ma',ma::text,true); perform set_config('attclose.ms',ms::text,true);
 perform set_config('attclose.staff',staff::text,true); perform set_config('attclose.restricted',restricted::text,true); perform set_config('attclose.ownerb',owner_b::text,true);
 perform set_config('attclose.ss',(select id::text from auth.sessions where user_id=staff limit 1),true);
 perform set_config('attclose.rs',(select id::text from auth.sessions where user_id=restricted limit 1),true);
 perform set_config('attclose.bs',(select id::text from auth.sessions where user_id=owner_b limit 1),true);
end $$;
-- Add a current-day session and paid coverage for two distinct students.
do $$
declare ia uuid:=current_setting('attclose.ia')::uuid; ca uuid:=current_setting('attclose.class')::uuid;
 ma uuid:=current_setting('attclose.ma')::uuid; sa uuid:=current_setting('attclose.sa')::uuid;
 sa2 uuid:=current_setting('attclose.sa2')::uuid;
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
 perform set_config('attclose.today_session',sid::text,true);
 perform set_config('attclose.today_o1',o1::text,true);
 perform set_config('attclose.today_o2',o2::text,true);
end $$;
-- A current-day enrolment with no generated fee and a separate zero-fee roster.
do $$
declare ia uuid:=current_setting('attclose.ia')::uuid; ca uuid:=current_setting('attclose.class')::uuid;
 ma uuid:=current_setting('attclose.ma')::uuid; s3 uuid; cz uuid; sid uuid;
 today date:=(clock_timestamp() at time zone 'Asia/Colombo')::date;
 m date:=date_trunc('month',today)::date; n date:=(m+interval '1 month')::date;
begin
 insert into public.students(institute_id,student_code,full_name) values(ia,'ALLOC-A3','Synthetic Unbilled') returning id into s3;
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,s3,ca,today,n,ma);
 select id into cz from public.classes where institute_id=ia and class_code='ALLOC-Z';
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,current_setting('attclose.sa')::uuid,cz,n,(n+interval '1 month')::date,ma);
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ia,cz,n+1,((n+1)+time '08:00') at time zone 'Asia/Colombo',((n+1)+time '09:00') at time zone 'Asia/Colombo','Zero fee room') returning id into sid;
 perform set_config('attclose.s3',s3::text,true); perform set_config('attclose.cz',cz::text,true); perform set_config('attclose.zero_session',sid::text,true);
end $$;
-- Set up a past held-session fixture with three unmarked students.
-- A separate real QR check-in verifies existing Present audit preservation.
do $$
declare ia uuid:=current_setting('attclose.ia')::uuid; ca uuid:=current_setting('attclose.class')::uuid;
 ma uuid:=current_setting('attclose.ma')::uuid; sa uuid:=current_setting('attclose.sa')::uuid;
 sa2 uuid:=current_setting('attclose.sa2')::uuid; s3 uuid:=current_setting('attclose.s3')::uuid;
 sid uuid:=current_setting('attclose.past_session')::uuid; m date; n date; paid_o uuid;
begin
 select date_trunc('month',session_date)::date into m from public.sessions where id=sid;
 n:=(m+interval '1 month')::date;
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,sa,ca,m,n,ma),(ia,sa2,ca,m,n,ma),(ia,s3,ca,m,n,ma);
 insert into public.fee_obligations(institute_id,class_id,student_id,period_start,period_end,fee_setting_id,policy_id,policy_source,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,scheduled_dates,eligible_dates,scheduled_days,eligible_days,rate_percent,base_amount,amount,due_date,created_by_membership_id)
 select institute_id,class_id,sa,period_start,period_end,fee_setting_id,policy_id,policy_source,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,scheduled_dates,eligible_dates,scheduled_days,eligible_days,rate_percent,base_amount,amount,due_date,created_by_membership_id from public.fee_obligations where id=current_setting('attclose.past_o')::uuid returning id into paid_o;
 perform set_config('attclose.paid_past_o',paid_o::text,true);
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('attclose.ia')::uuid; ib uuid:=current_setting('attclose.ib')::uuid;
 ca uuid:=current_setting('attclose.class')::uuid; ca2 uuid:=current_setting('attclose.class2')::uuid;
 sid uuid:=current_setting('attclose.past_session')::uuid; p jsonb; r jsonb;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 p:=public.preview_session_finalization(ia,ca,sid);
 if p->>'status'<>'PREVIEW' or p->'binding' is distinct from 'false'::jsonb or p->'summary'->>'not_marked_count'<>'3'
 or p->'summary'->>'roster_count'<>'3' or p->'summary'->>'absent_count'<>'0'
 or p->>'confirmation_token' !~ '^[0-9a-f]{64}$' then raise exception 'Initial preview mismatch'; end if;
 perform set_config('attclose.old_preview',p->>'confirmation_token',true);
 r:=public.preview_session_finalization(ia,ca,current_setting('attclose.today_session')::uuid);
 if r->>'status'<>'SESSION_NOT_ENDED' then raise exception 'Open session preview allowed'; end if;
 r:=public.preview_session_finalization(ia,ca,current_setting('attclose.cancelled')::uuid);
 if r->>'status'<>'SESSION_NOT_HELD' then raise exception 'Cancelled preview allowed'; end if;
 r:=public.preview_session_finalization(ia,ca,current_setting('attclose.rescheduled')::uuid);
 if r->>'status'<>'SESSION_NOT_HELD' then raise exception 'Superseded preview allowed'; end if;
 r:=public.preview_session_finalization(ia,ca,current_setting('attclose.finalised')::uuid);
 if r->>'status'<>'LEGACY_FINALIZATION_UNSUPPORTED' then raise exception 'Legacy closure accepted'; end if;
 r:=public.preview_session_finalization(ia,ca2,sid);
 if r->>'status'<>'INVALID_SESSION' then raise exception 'Wrong class accepted'; end if;
 begin perform public.preview_session_finalization(ib,ca,sid); raise exception 'Cross tenant preview allowed'; exception when insufficient_privilege then null; end;
 begin perform public.finalize_session_attendance(ia,ca,sid,p->>'confirmation_token',false); raise exception 'Unconfirmed closure allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.finalize_session_attendance(ia,ca,sid,null,true); raise exception 'Missing preview accepted'; exception when invalid_parameter_value then null; end;
 p:=public.record_cash_payment(ia,current_setting('attclose.sa')::uuid,array[current_setting('attclose.paid_past_o')::uuid],gen_random_uuid(),2000);
 if p->>'status'<>'CREATED' then raise exception 'Historical payment fixture failed'; end if;
 p:=public.record_cash_payment(ia,current_setting('attclose.sa2')::uuid,array[current_setting('attclose.past_o')::uuid],gen_random_uuid(),2000);
 if p->>'status'<>'CREATED' then raise exception 'Paid unmarked historical fixture failed'; end if;
 -- Separate real QR write proves unrelated attendance/audit are preserved.
 p:=public.record_cash_payment(ia,current_setting('attclose.sa')::uuid,array[current_setting('attclose.today_o1')::uuid],gen_random_uuid(),2000);
 if p->>'status'<>'CREATED' then raise exception 'Payment fixture failed'; end if;
 p:=public.issue_class_card(ia,current_setting('attclose.today_o1')::uuid);
 r:=public.record_card_attendance(ia,ca,current_setting('attclose.today_session')::uuid,p->>'qr_token','QR_SCAN');
 if r->>'status'<>'RECORDED' then raise exception 'QR fixture failed'; end if;
 perform set_config('attclose.present',(r->'attendance')::text,true);
end $$;
reset role;
-- Privileged CI-only historical Present fixture, with real settled
-- obligation and the existing storage guard. No production backdating API.
do $$
declare ia uuid:=current_setting('attclose.ia')::uuid; ca uuid:=current_setting('attclose.class')::uuid;
 sid uuid:=current_setting('attclose.past_session')::uuid; sa uuid:=current_setting('attclose.sa')::uuid;
 ma uuid:=current_setting('attclose.ma')::uuid; a app_private.attendance_records%rowtype; eid uuid;
begin
 select e.id into eid from public.enrolments e join public.sessions s on s.id=sid
 where e.institute_id=ia and e.class_id=ca and e.student_id=sa and e.start_date<=s.session_date and (e.end_date is null or e.end_date>s.session_date);
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,obligation_id,method,recorded_by_membership_id)
 values(ia,ca,sid,sa,eid,current_setting('attclose.paid_past_o')::uuid,'MANUAL_ROSTER',ma) returning * into a;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(ia,ma,'RECORD_MANUAL_ATTENDANCE','attendance_records',a.id,null,to_jsonb(a)||jsonb_build_object('manual_reason','CARD_NOT_ISSUED'));
 perform set_config('attclose.historical_present',to_jsonb(a)::text,true);
end $$;
-- Change the exact roster between preview and confirmation. Keep three
-- students but alter one reviewed directory name to prove count alone is insufficient.
update public.students set full_name='Synthetic Revised Name' where id=current_setting('attclose.s3')::uuid;
set local role authenticated;
do $$
declare ia uuid:=current_setting('attclose.ia')::uuid; ca uuid:=current_setting('attclose.class')::uuid;
 sid uuid:=current_setting('attclose.past_session')::uuid; p jsonb; r jsonb;
begin
 r:=public.finalize_session_attendance(ia,ca,sid,current_setting('attclose.old_preview'),true);
 if r->>'status'<>'PREVIEW_CHANGED' or r->'finalized' is distinct from 'false'::jsonb then raise exception 'Stale preview accepted'; end if;
 p:=public.preview_session_finalization(ia,ca,sid);
 if p->>'status'<>'PREVIEW' or p->>'confirmation_token'=current_setting('attclose.old_preview') then raise exception 'Fresh preview mismatch'; end if;
 perform set_config('attclose.token',p->>'confirmation_token',true);
 perform set_config('request.jwt.claim.sub',current_setting('attclose.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attclose.staff'),'role','authenticated','session_id',current_setting('attclose.ss'),'is_anonymous',false)::text,true);
 begin perform public.finalize_session_attendance(ia,ca,sid,p->>'confirmation_token',true); raise exception 'Payment-only staff finalized'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('attclose.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attclose.restricted'),'role','authenticated','session_id',current_setting('attclose.rs'),'is_anonymous',false)::text,true);
end $$;
reset role;
-- Forced finalization audit failure must leave no closure or absence.
alter table public.audit_events add constraint attclose_force_failure check(action<>'FINALIZE_SESSION_ATTENDANCE') not valid;
set local role authenticated;
do $$ declare failed_constraint text; begin
 begin perform public.finalize_session_attendance(current_setting('attclose.ia')::uuid,current_setting('attclose.class')::uuid,current_setting('attclose.past_session')::uuid,current_setting('attclose.token'),true);
 raise exception 'Forced failure accepted'; exception when check_violation then
 get stacked diagnostics failed_constraint=constraint_name;
 if failed_constraint is distinct from 'attclose_force_failure' then raise; end if;
 end;
end $$;
reset role;
do $$ begin
 if exists(select 1 from app_private.session_finalizations) or (select count(*) from app_private.attendance_records)<>2
 or exists(select 1 from public.sessions where id=current_setting('attclose.past_session')::uuid and finalised_at is not null)
 or exists(select 1 from public.audit_events where action='RECORD_ABSENCE') then raise exception 'Failed finalization leaked records'; end if;
end $$;
alter table public.audit_events drop constraint attclose_force_failure;
set local role authenticated;
do $$
declare ia uuid:=current_setting('attclose.ia')::uuid; ca uuid:=current_setting('attclose.class')::uuid;
 sid uuid:=current_setting('attclose.past_session')::uuid; r jsonb; replay jsonb;
begin
 r:=public.finalize_session_attendance(ia,ca,sid,current_setting('attclose.token'),true);
 if r->>'status'<>'FINALIZED' or r->'created' is distinct from 'true'::jsonb or r->'finalized' is distinct from 'true'::jsonb
 or r->'summary'->>'absent_count'<>'2' or r->'summary'->>'present_count'<>'1' or r->'summary'->>'not_marked_count'<>'0'
 or r->>'finalised_by_membership_id' is null then raise exception 'Finalization result incorrect'; end if;
 replay:=public.finalize_session_attendance(ia,ca,sid,current_setting('attclose.token'),true);
 if replay is distinct from (r||jsonb_build_object('status','ALREADY_FINALIZED','created',false)) then raise exception 'Replay changed closure'; end if;
 if public.preview_session_finalization(ia,ca,sid) is distinct from replay then raise exception 'Closed preview mismatch'; end if;
 r:=public.get_session_attendance_register(ia,ca,sid);
 if r->'roster_frozen' is distinct from 'true'::jsonb or r->'summary'->>'absent_count'<>'2'
 or r->'summary'->>'not_marked_count'<>'0' or r->'summary'->>'date_eligible_count'<>'3' or r->'items'->1->>'payment_status'<>'PAID' then raise exception 'Closed register mismatch'; end if;
end $$;
reset role;
set constraints all immediate;
-- A later retroactive enrolment must not alter the closed denominator.
do $$
declare ia uuid:=current_setting('attclose.ia')::uuid; ca uuid:=current_setting('attclose.class')::uuid;
 ma uuid:=current_setting('attclose.ma')::uuid; sid uuid:=current_setting('attclose.past_session')::uuid;
 s4 uuid; e4 uuid; m date;
begin
 select date_trunc('month',session_date)::date into m from public.sessions where id=sid;
 insert into public.students(institute_id,student_code,full_name) values(ia,'ALLOC-LATE','Synthetic Later Enrolment') returning id into s4;
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,s4,ca,m,(m+interval '1 month')::date,ma) returning id into e4;
 begin
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,status,method,recorded_by_membership_id)
 values(ia,ca,sid,s4,e4,'ABSENT','FINALIZATION',(select finalised_by_membership_id from app_private.session_finalizations where session_id=sid));
 raise exception 'Late enrolment injected into closed register'; exception when check_violation then null; end;
end $$;
set local role authenticated;
do $$ declare r jsonb;
begin
 r:=public.get_session_attendance_register(current_setting('attclose.ia')::uuid,current_setting('attclose.class')::uuid,current_setting('attclose.past_session')::uuid);
 if r->'summary'->>'roster_count'<>'3' or r->'summary'->>'absent_count'<>'2' or r->'summary'->>'date_eligible_count'<>'3' then raise exception 'Closed register expanded'; end if;
end $$;
reset role;
do $$ begin
 if (select count(*) from app_private.session_finalizations)<>1 or (select count(*) from app_private.attendance_records)<>4
 or (select count(*) from public.payment_transactions)<>3 or (select count(*) from public.payment_allocations)<>3
 or (select sum(amount) from public.payment_transactions)<>6000 or (select count(*) from public.audit_events)<>9
 or (select count(*) from public.audit_events where action='FINALIZE_SESSION_ATTENDANCE')<>1
 or (select count(*) from public.audit_events where action='RECORD_ABSENCE')<>2 then raise exception 'Finalization totals incorrect'; end if;
 if exists(select 1 from app_private.attendance_records a where a.status='ABSENT' and (select count(*) from public.audit_events e where e.institute_id=a.institute_id and e.entity_id=a.id and e.action='RECORD_ABSENCE' and e.after_data=to_jsonb(a) and e.actor_membership_id=a.recorded_by_membership_id)<>1) then raise exception 'Absence audit mismatch'; end if;
 if not exists(select 1 from app_private.attendance_records a join public.audit_events e on e.entity_id=a.id and e.institute_id=a.institute_id where to_jsonb(a)=current_setting('attclose.present')::jsonb and e.action='RECORD_CARD_ATTENDANCE' and e.after_data=to_jsonb(a)) then raise exception 'Existing Present audit changed'; end if;
 if not exists(select 1 from app_private.attendance_records a join public.audit_events e on e.entity_id=a.id and e.institute_id=a.institute_id where to_jsonb(a)=current_setting('attclose.historical_present')::jsonb and e.action='RECORD_MANUAL_ATTENDANCE' and e.after_data=to_jsonb(a)||jsonb_build_object('manual_reason','CARD_NOT_ISSUED')) then raise exception 'Finalized Present or manual audit changed'; end if;
 if has_function_privilege('anon','public.finalize_session_attendance(uuid,uuid,uuid,text,boolean)','EXECUTE') or has_function_privilege('anon','public.preview_session_finalization(uuid,uuid,uuid)','EXECUTE') or not has_function_privilege('authenticated','public.finalize_session_attendance(uuid,uuid,uuid,text,boolean)','EXECUTE') or has_table_privilege('authenticated','app_private.session_finalizations','SELECT,INSERT,UPDATE,DELETE') then raise exception 'Unexpected finalization grants'; end if;
end $$;
-- Retain original session and attendance snapshots before corrections.
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; sid uuid:=current_setting('attclose.past_session')::uuid;
begin
 perform set_config('attclose.absent_paid',(select id::text from app_private.attendance_records where institute_id=i and session_id=sid and student_id=current_setting('attclose.sa2')::uuid),true);
 perform set_config('attclose.absent_unbilled',(select id::text from app_private.attendance_records where institute_id=i and session_id=sid and student_id=current_setting('attclose.s3')::uuid),true);
 perform set_config('attclose.original_rows',(select jsonb_agg(to_jsonb(a) order by a.id)::text from app_private.attendance_records a),true);
 perform set_config('attclose.original_closure',(select to_jsonb(f)::text from app_private.session_finalizations f where f.session_id=sid),true);
end $$;
set local role authenticated;
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; c uuid:=current_setting('attclose.class')::uuid; sid uuid:=current_setting('attclose.past_session')::uuid;
 original_id uuid:=(current_setting('attclose.historical_present')::jsonb->>'id')::uuid;
 paid_id uuid:=current_setting('attclose.absent_paid')::uuid; unpaid_id uuid:=current_setting('attclose.absent_unbilled')::uuid;
 rid uuid:=gen_random_uuid(); rid2 uuid:=gen_random_uuid(); r jsonb; first_c jsonb; second_c jsonb; p jsonb;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 r:=public.correct_session_attendance(i,c,current_setting('attclose.today_session')::uuid,(current_setting('attclose.present')::jsonb->>'id')::uuid,gen_random_uuid(),0,'ABSENT','Incorrect recording');
 if r->>'status'<>'SESSION_NOT_FINALIZED' then raise exception 'Open-session correction accepted'; end if;
 r:=public.correct_session_attendance(i,c,sid,gen_random_uuid(),gen_random_uuid(),0,'PRESENT','Verified attendance');
 if r->>'status'<>'ATTENDANCE_NOT_FOUND' then raise exception 'Unknown attendance accepted'; end if;
 begin perform public.correct_session_attendance(i,c,sid,original_id,gen_random_uuid(),0,'ABSENT','  '); raise exception 'Blank reason accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.correct_session_attendance(i,c,sid,original_id,gen_random_uuid(),0,'EXCUSED','Invalid status'); raise exception 'Excused accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.correct_session_attendance(current_setting('attclose.ib')::uuid,c,sid,original_id,gen_random_uuid(),0,'ABSENT','Incorrect recording'); raise exception 'Cross tenant correction allowed'; exception when insufficient_privilege then null; end;
 r:=public.correct_session_attendance(i,c,sid,unpaid_id,gen_random_uuid(),0,'PRESENT','Verified attendance');
 if r->>'status'<>'PAYMENT_REQUIRED' then raise exception 'Ungenerated obligation override allowed'; end if;
 r:=public.correct_session_attendance(i,c,sid,original_id,gen_random_uuid(),0,'PRESENT','Already present');
 if r->>'status'<>'NO_CHANGE' or r->>'current_version'<>'0' then raise exception 'No-change mismatch'; end if;
 r:=public.correct_session_attendance(i,c,sid,original_id,rid,0,'ABSENT','  Incorrect recording  ');
 first_c:=r->'correction';
 if r->>'status'<>'CORRECTED' or r->'created' is distinct from 'true'::jsonb or first_c->>'version'<>'1'
 or first_c->>'from_status'<>'PRESENT' or first_c->>'to_status'<>'ABSENT' or first_c->>'reason'<>'Incorrect recording' or first_c?'request_id' then raise exception 'First correction mismatch'; end if;
 r:=public.correct_session_attendance(i,c,sid,original_id,rid,0,'ABSENT','Incorrect recording');
 if r->>'status'<>'EXISTING' or r->'correction' is distinct from first_c or r->'created' is distinct from 'false'::jsonb then raise exception 'Retry changed correction'; end if;
 begin perform public.correct_session_attendance(i,c,sid,original_id,rid,0,'ABSENT','Different reason'); raise exception 'Request conflict accepted'; exception when invalid_parameter_value then null; end;
 r:=public.correct_session_attendance(i,c,sid,original_id,rid2,0,'PRESENT','Verified attendance');
 if r->>'status'<>'VERSION_CHANGED' or r->>'current_version'<>'1' or r->>'current_status'<>'ABSENT' then raise exception 'Stale correction accepted'; end if;
 p:=public.get_session_attendance_register(i,c,sid);
 if p->'summary'->>'present_count'<>'0' or p->'summary'->>'absent_count'<>'3' or p->'summary'->>'roster_count'<>'3'
 or p->'items'->0->>'original_attendance_status'<>'PRESENT' or p->'items'->0->>'attendance_status'<>'ABSENT' or p->'items'->0->>'correction_version'<>'1' then raise exception 'Effective register mismatch'; end if;
 r:=public.correct_session_attendance(i,c,sid,original_id,rid2,1,'PRESENT','Verified attendance');
 second_c:=r->'correction';
 if r->>'status'<>'CORRECTED' or second_c->>'version'<>'2' or second_c->>'paid_obligation_id' is distinct from current_setting('attclose.paid_past_o') then raise exception 'Restore paid Present failed'; end if;
 r:=public.correct_session_attendance(i,c,sid,original_id,rid,0,'ABSENT','Incorrect recording');
 if r->>'status'<>'EXISTING' or r->'correction' is distinct from first_c then raise exception 'Old retry changed event'; end if;
 p:=public.list_attendance_corrections(i,c,sid,original_id,null,1);
 if p->'items'->0 is distinct from second_c or p->'has_more' is distinct from 'true'::jsonb or p->>'next_before_version'<>'2' then raise exception 'History first page mismatch'; end if;
 p:=public.list_attendance_corrections(i,c,sid,original_id,2,1);
 if p->'items'->0 is distinct from first_c or p->'has_more' is distinct from 'false'::jsonb or p->'next_before_version' is distinct from 'null'::jsonb then raise exception 'History second page mismatch'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('attclose.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attclose.staff'),'role','authenticated','session_id',current_setting('attclose.ss'),'is_anonymous',false)::text,true);
 begin perform public.correct_session_attendance(i,c,sid,paid_id,gen_random_uuid(),0,'PRESENT','Verified attendance'); raise exception 'Payment staff corrected'; exception when insufficient_privilege then null; end;
 begin perform public.list_attendance_corrections(i,c,sid,original_id); raise exception 'Payment staff read history'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('attclose.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attclose.restricted'),'role','authenticated','session_id',current_setting('attclose.rs'),'is_anonymous',false)::text,true);
end $$;
reset role;
-- Failed audit must roll back correction event.
alter table public.audit_events add constraint attcorr_force_failure check(action<>'CORRECT_ATTENDANCE') not valid;
set local role authenticated;
do $$ declare failed_constraint text; begin
 begin
 perform public.correct_session_attendance(current_setting('attclose.ia')::uuid,current_setting('attclose.class')::uuid,current_setting('attclose.past_session')::uuid,current_setting('attclose.absent_paid')::uuid,gen_random_uuid(),0,'PRESENT','Verified attendance');
 raise exception 'Audit failure did not roll back';
 exception when check_violation then get stacked diagnostics failed_constraint=constraint_name; if failed_constraint is distinct from 'attcorr_force_failure' then raise; end if; end;
end $$;
reset role;
alter table public.audit_events drop constraint attcorr_force_failure;
do $$ begin
 if (select count(*) from app_private.attendance_corrections)<>2 then raise exception 'Failed correction leaked event'; end if;
end $$;
set local role authenticated;
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; c uuid:=current_setting('attclose.class')::uuid; sid uuid:=current_setting('attclose.past_session')::uuid; paid_id uuid:=current_setting('attclose.absent_paid')::uuid; r jsonb; p jsonb;
begin
 r:=public.correct_session_attendance(i,c,sid,paid_id,gen_random_uuid(),0,'PRESENT','Verified attendance');
 if r->>'status'<>'CORRECTED' or r->'correction'->>'paid_obligation_id' is distinct from current_setting('attclose.past_o') or r->'correction'->>'from_status'<>'ABSENT' then raise exception 'Paid historical absence correction failed'; end if;
 p:=public.get_session_attendance_register(i,c,sid);
 if p->'summary'->>'present_count'<>'2' or p->'summary'->>'absent_count'<>'1' or p->'summary'->>'date_eligible_count'<>'3' or p->'items'->1->>'original_attendance_status'<>'ABSENT' or p->'items'->1->>'attendance_status'<>'PRESENT' or p->'items'->1->>'method'<>'FINALIZATION' then raise exception 'Corrected register mismatch'; end if;
 p:=public.preview_session_finalization(i,c,sid);
 if p->>'status'<>'ALREADY_FINALIZED' or p->'summary'->>'present_count'<>'1' or p->'summary'->>'absent_count'<>'2' then raise exception 'Original finalization summary changed'; end if;
 begin perform 1 from app_private.attendance_corrections; raise exception 'Direct correction read allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if (select jsonb_agg(to_jsonb(a) order by a.id) from app_private.attendance_records a) is distinct from current_setting('attclose.original_rows')::jsonb
 or (select to_jsonb(f) from app_private.session_finalizations f where f.session_id=current_setting('attclose.past_session')::uuid) is distinct from current_setting('attclose.original_closure')::jsonb then raise exception 'Original evidence mutated'; end if;
 if (select count(*) from app_private.attendance_corrections)<>3 or (select count(*) from public.audit_events where action='CORRECT_ATTENDANCE')<>3 or (select count(*) from public.audit_events)<>12 or (select count(*) from public.payment_transactions)<>3 or (select sum(amount) from public.payment_transactions)<>6000 then raise exception 'Correction totals mismatch'; end if;
 if exists(select 1 from app_private.attendance_corrections x where (select count(*) from public.audit_events e where e.institute_id=x.institute_id and e.entity_id=x.attendance_id and e.actor_membership_id=x.corrected_by_membership_id and e.action='CORRECT_ATTENDANCE' and e.reason=x.reason and e.after_data=(to_jsonb(x)-'request_id')||jsonb_build_object('effective_status',x.to_status))<>1) then raise exception 'Correction audit mismatch'; end if;
 begin update app_private.attendance_corrections set reason='Silent change'; raise exception 'Mutable corrections'; exception when object_not_in_prerequisite_state then null; end;
 begin delete from app_private.attendance_corrections; raise exception 'Deletable corrections'; exception when object_not_in_prerequisite_state then null; end;
 if has_table_privilege('authenticated','app_private.attendance_corrections','SELECT,INSERT,UPDATE,DELETE,TRUNCATE') or has_table_privilege('anon','app_private.attendance_corrections','SELECT,INSERT,UPDATE,DELETE,TRUNCATE') or has_function_privilege('anon','public.correct_session_attendance(uuid,uuid,uuid,uuid,uuid,integer,text,text)','EXECUTE') or not has_function_privilege('authenticated','public.correct_session_attendance(uuid,uuid,uuid,uuid,uuid,integer,text,text)','EXECUTE') then raise exception 'Correction privilege mismatch'; end if;
end $$;
select 'ATT-04.3 audited attendance corrections assertions completed' as test_result;
rollback;
