-- CARD-02.3 rollback-only authenticated lifecycle tests.
begin;
do $$
declare owner_a uuid:='00000000-0000-0000-0000-000000000001'; owner_b uuid:=gen_random_uuid(); staff uuid:=gen_random_uuid(); restricted uuid:=gen_random_uuid();
 ia uuid; ib uuid; ma uuid; mb uuid; ms uuid; mr uuid; sa uuid; sa2 uuid; sb uuid; ca uuid; ca2 uuid; cz uuid; cb uuid; fa uuid; fa2 uuid; fz uuid; fb uuid; pol uuid;
 oa uuid; oa2 uuid; oa3 uuid; ob uuid; oz uuid; tx uuid; txb uuid; bad uuid; al uuid; m date:=(date_trunc('month',now() at time zone 'Asia/Colombo')+interval '1 month')::date; d date[]:=array[m+1,m+8]; x record; teacher_a uuid; teacher_b uuid; past_m date:=(m-interval '2 months')::date; past_o uuid; past_card uuid;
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
 insert into auth.sessions(id,user_id) values(gen_random_uuid(),staff),(gen_random_uuid(),restricted),(gen_random_uuid(),owner_b);
 perform set_config('lifecycle.past_o',past_o::text,true);
 perform set_config('lifecycle.ia',ia::text,true); perform set_config('lifecycle.ib',ib::text,true);
 perform set_config('lifecycle.sa',sa::text,true); perform set_config('lifecycle.sa2',sa2::text,true); perform set_config('lifecycle.sb',sb::text,true);
 perform set_config('lifecycle.oa',oa::text,true); perform set_config('lifecycle.oa2',oa2::text,true); perform set_config('lifecycle.oa3',oa3::text,true); perform set_config('lifecycle.ob',ob::text,true); perform set_config('lifecycle.oz',oz::text,true);
 perform set_config('lifecycle.ma',ma::text,true); perform set_config('lifecycle.ms',ms::text,true);
 perform set_config('lifecycle.staff',staff::text,true); perform set_config('lifecycle.restricted',restricted::text,true); perform set_config('lifecycle.ownerb',owner_b::text,true);
 perform set_config('lifecycle.ss',(select id::text from auth.sessions where user_id=staff limit 1),true);
 perform set_config('lifecycle.rs',(select id::text from auth.sessions where user_id=restricted limit 1),true);
 perform set_config('lifecycle.bs',(select id::text from auth.sessions where user_id=owner_b limit 1),true);
end $$;

update public.students set email='card-ci@example.invalid',phone_e164='+94712345678' where id=current_setting('lifecycle.sa')::uuid;
set local role authenticated;
do $$
declare ia uuid:=current_setting('lifecycle.ia')::uuid; ib uuid:=current_setting('lifecycle.ib')::uuid; sa uuid:=current_setting('lifecycle.sa')::uuid; oa uuid:=current_setting('lifecycle.oa')::uuid; oa2 uuid:=current_setting('lifecycle.oa2')::uuid; r jsonb; h jsonb; p jsonb; cid uuid; token text; request_id uuid:=gen_random_uuid(); email_req uuid:=gen_random_uuid(); share_req uuid:=gen_random_uuid(); d text;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 perform public.recipient_operation(ia,'UPSERT_NOTIFICATION_RECIPIENT',jsonb_build_object('student_id',sa,'purpose','CARD','recipient_type','STUDENT','channel','EMAIL','permission_status','RECORDED','contact_verified',true));
 p:=public.record_cash_payment(ia,sa,array[oa,oa2],request_id,3200);
 if p->>'status'<>'CREATED' then raise exception 'Payment not created'; end if;
 h:=public.get_class_card_history(ia,oa);
 if jsonb_array_length(h->'items')<>1 or h->'items'->0->>'card_status'<>'ACTIVE' then raise exception 'Automatic card missing'; end if;
 cid:=(h->'items'->0->>'card_id')::uuid;
 h:=public.get_class_card_history(ia,oa2);
 if jsonb_array_length(h->'items')<>1 then raise exception 'Multi-allocation card missing'; end if;
 r:=public.issue_class_card(ia,oa);
 if r->>'status'<>'EXISTING' or r->>'qr_token' is not null or (r->>'card_id')::uuid<>cid then raise exception 'Issuance replay wrong'; end if;
 r:=public.recover_class_card_token(ia,cid); token:=r->>'qr_token';
 if token is null or token !~ '^[0-9a-f]{64}$' or public.recover_class_card_token(ia,cid)->>'qr_token'<>token then raise exception 'Token not recoverable'; end if;
 r:=public.get_recoverable_class_card_document(ia,cid);
 if r->>'qr_token'<>token or r->'teacher_names'<>'["Teacher Alpha","Teacher Beta"]'::jsonb then raise exception 'Document incorrect'; end if;
 p:=public.record_cash_payment(ia,sa,array[oa,oa2],request_id,3200);
 if p->>'status'<>'EXISTING' or jsonb_array_length(public.get_class_card_history(ia,oa)->'items')<>1 then raise exception 'Payment replay duplicated card'; end if;
 r:=public.get_class_card_email_status(ia,cid);
 if r->>'status'<>'QUEUED' or (r->>'delivery_confirmed')::boolean or r?'recipient_id' or r?'destination' then raise exception 'Email status wrong'; end if;
 r:=public.request_class_card_email(ia,cid,email_req);
 if r->>'status'<>'QUEUED' or public.request_class_card_email(ia,cid,email_req)->>'status'<>'QUEUED' then raise exception 'Email request replay wrong'; end if;
 begin perform public.recover_class_card_token(ib,cid); raise exception 'Foreign token recovered'; exception when insufficient_privilege then null; end;
 begin perform public.record_class_card_share(ia,cid,token,share_req); raise exception 'Email contact allowed WhatsApp share'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_RECIPIENT_UNAVAILABLE' then raise; end if; end;
 perform set_config('lifecycle.email_card',cid::text,true);
 perform set_config('lifecycle.token',token,true);
end $$;
reset role;
do $$
declare ia uuid:=current_setting('lifecycle.ia')::uuid; cid uuid:=current_setting('lifecycle.email_card')::uuid; r jsonb;
begin
 if encode(app_private.class_card_hmac(decode(repeat('0b',20)||repeat('00',12),'hex'),convert_to('Hi There','UTF8')),'hex')<>'b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7' then raise exception 'HMAC vector mismatch'; end if;
 r:=app_private.simulate_class_card_email(ia,cid,true);
 if r->>'status'<>'RETRY_WAIT' or (r->>'attempt_count')::int<>1 then raise exception 'Simulation backoff missing'; end if;
 r:=app_private.simulate_class_card_email(ia,cid,false);
 if (r->>'attempt_count')::int<>1 then raise exception 'Backoff bypassed'; end if;
 update app_private.class_card_email_jobs set available_at=clock_timestamp()-interval '1 second' where institute_id=ia and card_id=cid;
 r:=app_private.simulate_class_card_email(ia,cid,false);
 if r->>'status'<>'SIMULATED_SENT' or (r->>'attempt_count')::int<>2 or (r->>'delivery_confirmed')::boolean then raise exception 'Simulation misreported'; end if;
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('lifecycle.ia')::uuid; sa uuid:=current_setting('lifecycle.sa')::uuid; cid uuid:=current_setting('lifecycle.email_card')::uuid; token text:=current_setting('lifecycle.token'); nextid uuid; r jsonb; d text; share_req uuid:=gen_random_uuid();
begin
 perform public.recipient_operation(ia,'UPSERT_NOTIFICATION_RECIPIENT',jsonb_build_object('student_id',sa,'purpose','CARD','recipient_type','STUDENT','channel','WHATSAPP','permission_status','RECORDED','contact_verified',true));
 r:=public.record_class_card_share(ia,cid,token,share_req);
 if r->>'status'<>'AUTHORIZED' or (r->>'delivery_confirmed')::boolean or public.record_class_card_share(ia,cid,token,share_req)->>'status'<>'EXISTING' then raise exception 'Manual share wrong'; end if;
 r:=public.change_class_card(ia,cid,'REPLACE','LOST'); nextid:=(r->>'card_id')::uuid;
 if r->>'qr_token'=token or public.recover_class_card_token(ia,nextid)->>'qr_token'<>r->>'qr_token' then raise exception 'Replacement recovery wrong'; end if;
 begin perform public.recover_class_card_token(ia,cid); raise exception 'Old card recoverable'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_NOT_ACTIVE' then raise; end if; end;
 perform public.change_class_card(ia,nextid,'REVOKE','COMPROMISED');
 begin perform public.get_recoverable_class_card_document(ia,nextid); raise exception 'Revoked card download allowed'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_NOT_ACTIVE' then raise; end if; end;
end $$;
reset role;
set constraints all immediate;
do $$ begin
 if (select count(*) from public.payment_transactions)<>1 or (select count(*) from public.payment_allocations)<>2 or (select count(*) from app_private.class_card_tokens)<>3 or (select count(*) from app_private.class_card_artifact_sources)<>3 or (select count(*) from public.audit_events where action='CLASS_CARD_SHARE_AUTHORIZED')<>1 or (select count(*) from public.audit_events where action='CLASS_CARD_EMAIL_REQUESTED')<>1 then raise exception 'Card payment or audit counts incorrect'; end if;
 if has_table_privilege('authenticated','app_private.class_card_recovery_keys','SELECT') or has_table_privilege('authenticated','app_private.class_card_artifact_sources','SELECT') or has_table_privilege('authenticated','app_private.class_card_email_jobs','SELECT') or has_function_privilege('authenticated','app_private.simulate_class_card_email(uuid,uuid,boolean)','EXECUTE') or has_function_privilege('anon','public.recover_class_card_token(uuid,uuid)','EXECUTE') then raise exception 'Private card privilege exposed'; end if;
end $$;
select 'CARD-01/04 issuance, recovery, email simulation and sharing assertions completed' as test_result;
rollback;
