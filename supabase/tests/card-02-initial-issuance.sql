-- CARD-02.2 rollback-only gated issuance tests.
begin;
do $$
declare owner_a uuid:='00000000-0000-0000-0000-000000000001'; owner_b uuid:=gen_random_uuid(); staff uuid:=gen_random_uuid(); restricted uuid:=gen_random_uuid();
 ia uuid; ib uuid; ma uuid; mb uuid; ms uuid; mr uuid; sa uuid; sa2 uuid; sb uuid; ca uuid; ca2 uuid; cz uuid; cb uuid; fa uuid; fa2 uuid; fz uuid; fb uuid; pol uuid;
 oa uuid; oa2 uuid; oa3 uuid; ob uuid; oz uuid; tx uuid; txb uuid; bad uuid; al uuid; m date:=(date_trunc('month',now() at time zone 'Asia/Colombo')+interval '1 month')::date; d date[]:=array[m+1,m+8]; x record; teacher_a uuid; teacher_b uuid;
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
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,created_by_membership_id) values(ia,ca,2000,'MONTHLY','{"day":31}',m,ma) returning id into fa;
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
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,sa,ca,m,(m+interval '1 month')::date,ma),(ia,sa,ca2,m,(m+interval '1 month')::date,ma);
 insert into public.teachers(institute_id,teacher_code,full_name) values(ia,'CARD-A','Teacher Alpha') returning id into teacher_a;
 insert into public.teachers(institute_id,teacher_code,full_name) values(ia,'CARD-B','Teacher Beta') returning id into teacher_b;
 insert into public.class_teacher_assignments(institute_id,class_id,teacher_id,effective_from,effective_to)
 values(ia,ca,teacher_a,m,null),(ia,ca,teacher_b,m,null);
 insert into auth.sessions(id,user_id) values(gen_random_uuid(),staff),(gen_random_uuid(),restricted),(gen_random_uuid(),owner_b);
 perform set_config('issuecard.ia',ia::text,true); perform set_config('issuecard.ib',ib::text,true);
 perform set_config('issuecard.sa',sa::text,true); perform set_config('issuecard.sa2',sa2::text,true); perform set_config('issuecard.sb',sb::text,true);
 perform set_config('issuecard.oa',oa::text,true); perform set_config('issuecard.oa2',oa2::text,true); perform set_config('issuecard.oa3',oa3::text,true); perform set_config('issuecard.ob',ob::text,true); perform set_config('issuecard.oz',oz::text,true);
 perform set_config('issuecard.ma',ma::text,true); perform set_config('issuecard.ms',ms::text,true);
 perform set_config('issuecard.staff',staff::text,true); perform set_config('issuecard.restricted',restricted::text,true); perform set_config('issuecard.ownerb',owner_b::text,true);
 perform set_config('issuecard.ss',(select id::text from auth.sessions where user_id=staff limit 1),true);
 perform set_config('issuecard.rs',(select id::text from auth.sessions where user_id=restricted limit 1),true);
 perform set_config('issuecard.bs',(select id::text from auth.sessions where user_id=owner_b limit 1),true);
end $$;
-- The endpoint is intentionally gated. Privileged CI calls exercise the
-- actual authorization checks using simulated user JWT claims, never bypass
-- lock_people_actor. Client roles must not be able to execute either wrapper.
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 begin perform public.issue_class_card(current_setting('issuecard.ia')::uuid,current_setting('issuecard.oa')::uuid); raise exception 'Gated wrapper executable'; exception when insufficient_privilege then null; end;
 begin perform app_private.issue_class_card(current_setting('issuecard.ia')::uuid,current_setting('issuecard.oa')::uuid); raise exception 'Gated helper executable'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$
declare ia uuid:=current_setting('issuecard.ia')::uuid; ib uuid:=current_setting('issuecard.ib')::uuid;
 sa uuid:=current_setting('issuecard.sa')::uuid; sa2 uuid:=current_setting('issuecard.sa2')::uuid;
 oa uuid:=current_setting('issuecard.oa')::uuid; oa2 uuid:=current_setting('issuecard.oa2')::uuid;
 oa3 uuid:=current_setting('issuecard.oa3')::uuid; ob uuid:=current_setting('issuecard.ob')::uuid; oz uuid:=current_setting('issuecard.oz')::uuid;
 result jsonb; replay jsonb; token text; cid uuid; d text; p jsonb;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 begin perform public.issue_class_card(ia,oa); raise exception 'Unpaid issuance succeeded'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_PAYMENT_REQUIRED' then raise; end if; end;
 begin perform public.issue_class_card(ia,oz); raise exception 'Zero fee issuance succeeded'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_PAYMENT_REQUIRED' then raise; end if; end;
 begin perform public.issue_class_card(ia,ob); raise exception 'Foreign obligation exposed'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_OBLIGATION_NOT_FOUND' then raise; end if; end;
 begin perform public.issue_class_card(ib,ob); raise exception 'Foreign institute allowed'; exception when insufficient_privilege then null; end;
 p:=public.record_cash_payment(ia,sa,array[oa,oa2],gen_random_uuid(),3200);
 if p->>'status'<>'CREATED' then raise exception 'Fixture payment failed'; end if;
 result:=public.issue_class_card(ia,oa); token:=result->>'qr_token'; cid:=(result->>'card_id')::uuid;
 if result->>'status'<>'CREATED' or token is null or token !~ '^[0-9a-f]{64}$' or (result->>'obligation_id')::uuid<>oa or (result->>'student_id')::uuid<>sa
 or result->>'student_code'<>'ALLOC-A' or result->>'student_name'<>'Synthetic A' or result->>'class_name'<>'Synthetic A'
 or result->'teacher_names' is distinct from '["Teacher Alpha","Teacher Beta"]'::jsonb
 or (result->>'payment_completion_at')::timestamptz is distinct from (p->'transaction'->>'collected_at')::timestamptz
 or (result->>'payment_completion_date')::date is distinct from ((p->'transaction'->>'collected_at')::timestamptz at time zone 'Asia/Colombo')::date
 or (result->>'period_end')::date<>((result->>'period_start')::date+interval '1 month')::date then
   raise exception 'Incorrect initial card metadata (token omitted from error)';
 end if;
 if not exists(select 1 from app_private.class_card_tokens c where c.id=cid and c.token_digest=app_private.class_card_token_digest(token) and c.issued_by_membership_id=current_setting('issuecard.ma')::uuid) then raise exception 'Incorrect stored digest or issuer'; end if;
 replay:=public.issue_class_card(ia,oa);
 if replay->>'status'<>'EXISTING' or replay->>'qr_token' is not null or (replay->>'card_id')::uuid<>cid or (replay-'status'-'qr_token') is distinct from (result-'status'-'qr_token') then raise exception 'Duplicate issuance changed card'; end if;
 if exists(select 1 from public.audit_events e where e.entity_id=cid and (e.after_data::text like '%'||token||'%' or e.after_data?'token_digest' or e.after_data?'qr_token')) then raise exception 'Token leaked into audit'; end if;
 p:=public.record_cash_payment(ia,sa2,array[oa3],gen_random_uuid(),2000);
 begin perform public.issue_class_card(ia,oa3); raise exception 'Card issued without enrolment'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_COVERAGE_INACTIVE' then raise; end if; end;
 update public.students set active=false where id=sa2;
 begin perform public.issue_class_card(ia,oa3); raise exception 'Archived student issued card'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_COVERAGE_INACTIVE' then raise; end if; end;
 perform set_config('request.jwt.claim.sub',current_setting('issuecard.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('issuecard.staff'),'role','authenticated','session_id',current_setting('issuecard.ss'),'is_anonymous',false)::text,true);
 result:=public.issue_class_card(ia,oa2);
 if result->>'status'<>'CREATED' or result->'teacher_names' is distinct from '[]'::jsonb or result->>'qr_token' is null or not exists(select 1 from app_private.class_card_tokens c where c.id=(result->>'card_id')::uuid and c.issued_by_membership_id=current_setting('issuecard.ms')::uuid) then raise exception 'Delegated issuance failed'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('issuecard.staff'),'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.issue_class_card(ia,oa2); raise exception 'Invalid session issued card'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('issuecard.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('issuecard.restricted'),'role','authenticated','session_id',current_setting('issuecard.rs'),'is_anonymous',false)::text,true);
 begin perform public.issue_class_card(ia,oa2); raise exception 'Restricted staff issued card'; exception when insufficient_privilege then null; end;
end $$;
set constraints all immediate;
do $$ begin
 if (select count(*) from app_private.class_card_tokens)<>2 or (select count(*) from public.payment_transactions)<>2 or (select count(*) from public.payment_allocations)<>3 or (select sum(amount) from public.payment_transactions)<>5200 or (select count(*) from public.audit_events where action='ISSUE_CLASS_CARD')<>2 or (select count(*) from public.audit_events where action='RECORD_CASH_PAYMENT')<>2 then raise exception 'Incorrect issuance or payment reconciliation'; end if;
 if has_function_privilege('authenticated','public.issue_class_card(uuid,uuid)','EXECUTE') or has_function_privilege('anon','public.issue_class_card(uuid,uuid)','EXECUTE') or has_function_privilege('authenticated','app_private.issue_class_card(uuid,uuid)','EXECUTE') or has_function_privilege('anon','app_private.issue_class_card(uuid,uuid)','EXECUTE') or (select prosecdef from pg_proc where oid='public.issue_class_card(uuid,uuid)'::regprocedure) then raise exception 'Issuance gate not enforced'; end if;
end $$;
select 'CARD-02.2 gated issuance assertions completed' as test_result;
rollback;
