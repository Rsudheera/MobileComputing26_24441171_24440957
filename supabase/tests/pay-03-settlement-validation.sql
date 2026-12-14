-- PAY-03.4 rollback-only preflight and failure-path tests.
begin;
do $$
declare owner_a uuid:='00000000-0000-0000-0000-000000000001'; owner_b uuid:=gen_random_uuid(); staff uuid:=gen_random_uuid(); restricted uuid:=gen_random_uuid();
 ia uuid; ib uuid; ma uuid; mb uuid; ms uuid; mr uuid; sa uuid; sa2 uuid; sb uuid; ca uuid; ca2 uuid; cz uuid; cb uuid; fa uuid; fa2 uuid; fz uuid; fb uuid; pol uuid;
 oa uuid; oa2 uuid; oa3 uuid; ob uuid; oz uuid; tx uuid; txb uuid; bad uuid; al uuid; m date:=date '2028-02-01'; d date[]:=array[date '2028-02-02',date '2028-02-09']; x record;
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
   values(x.i,x.c,x.s,m,date '2028-03-01',x.f,case when x.rate=0 then pol else null end,case when x.rate=0 then 'CLASS' else 'SYSTEM_DEFAULT' end,true,50,case when x.rate=0 then 0 else 60 end,d,case when x.eligible=1 then array[d[1]] else d end,2,x.eligible,x.rate,case when x.i=ib then 9000 else 2000 end,x.amt,date '2028-02-29',x.a);
 end loop;
 select id into oa from public.fee_obligations where institute_id=ia and student_id=sa and class_id=ca;
 select id into oa2 from public.fee_obligations where institute_id=ia and student_id=sa and class_id=ca2;
 select id into oa3 from public.fee_obligations where institute_id=ia and student_id=sa2 and class_id=ca;
 select id into oz from public.fee_obligations where institute_id=ia and student_id=sa and class_id=cz;
 select id into ob from public.fee_obligations where institute_id=ib and student_id=sb and class_id=cb;
 insert into auth.sessions(id,user_id) values(gen_random_uuid(),staff),(gen_random_uuid(),restricted),(gen_random_uuid(),owner_b);
 perform set_config('payval.ia',ia::text,true); perform set_config('payval.ib',ib::text,true);
 perform set_config('payval.sa',sa::text,true); perform set_config('payval.sa2',sa2::text,true); perform set_config('payval.sb',sb::text,true);
 perform set_config('payval.oa',oa::text,true); perform set_config('payval.oa2',oa2::text,true); perform set_config('payval.oa3',oa3::text,true); perform set_config('payval.ob',ob::text,true); perform set_config('payval.oz',oz::text,true);
 perform set_config('payval.ma',ma::text,true); perform set_config('payval.ms',ms::text,true);
 perform set_config('payval.staff',staff::text,true); perform set_config('payval.restricted',restricted::text,true); perform set_config('payval.ownerb',owner_b::text,true);
 perform set_config('payval.ss',(select id::text from auth.sessions where user_id=staff limit 1),true);
 perform set_config('payval.rs',(select id::text from auth.sessions where user_id=restricted limit 1),true);
 perform set_config('payval.bs',(select id::text from auth.sessions where user_id=owner_b limit 1),true);
end $$;
-- Inject a failure after header and allocations have been inserted, in CI only.
alter table public.audit_events add constraint ci_reject_cash_audit check(action<>'RECORD_CASH_PAYMENT') not valid;
set local role authenticated;
do $$
declare ia uuid:=current_setting('payval.ia')::uuid; ib uuid:=current_setting('payval.ib')::uuid;
 sa uuid:=current_setting('payval.sa')::uuid; sa2 uuid:=current_setting('payval.sa2')::uuid; sb uuid:=current_setting('payval.sb')::uuid;
 oa uuid:=current_setting('payval.oa')::uuid; oa2 uuid:=current_setting('payval.oa2')::uuid; oa3 uuid:=current_setting('payval.oa3')::uuid; ob uuid:=current_setting('payval.ob')::uuid; oz uuid:=current_setting('payval.oz')::uuid;
 k uuid:=gen_random_uuid(); res jsonb; d text;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 res:=public.preview_cash_payment(ia,sa,array[oa,oa2]);
 if res->>'status'<>'READY' or (res->>'binding')::boolean is distinct from false or (res->>'total_amount')::numeric<>3200 or (res->>'obligation_count')::integer<>2 or jsonb_array_length(res->'items')<>2 or res->>'currency'<>'LKR' then raise exception 'Incorrect quote %',res; end if;
 if res is distinct from public.preview_cash_payment(ia,sa,array[oa2,oa]) then raise exception 'Selection order affects quote'; end if;
 if exists(select 1 from public.payment_transactions) or exists(select 1 from public.payment_allocations) then raise exception 'Preview wrote ledger'; end if;
 begin perform public.preview_cash_payment(ia,sa,array[oa,oa]); raise exception 'Duplicate selection accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.preview_cash_payment(ia,sa,array[]::uuid[]); raise exception 'Empty selection accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.preview_cash_payment(ia,sa,array[[oa,oa2],[oa,oa2]]); raise exception 'Multidimensional selection accepted'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'INVALID_PAYMENT_SELECTION' then raise; end if; end;
 begin perform public.record_cash_payment(ia,sa,array[[oa,oa2],[oa,oa2]],gen_random_uuid(),3200); raise exception 'Multidimensional recording accepted'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'INVALID_PAYMENT_SELECTION' then raise; end if; end;
 begin perform public.preview_cash_payment(ia,sa,array[oa,null::uuid]); raise exception 'Null selection accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.preview_cash_payment(ia,sa,array_fill(oa,array[51])); raise exception 'Too many items accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.preview_cash_payment(ia,sa,array[oa,oa3]); raise exception 'Other student accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.preview_cash_payment(ia,sa,array[oa,ob]); raise exception 'Foreign obligation accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.preview_cash_payment(ia,sa,array[oa,oz]); raise exception 'Zero obligation accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.preview_cash_payment(ib,sb,array[ob]); raise exception 'Foreign institute accepted'; exception when insufficient_privilege then null; end;
 begin
   perform public.record_cash_payment(ia,sa,array[oa],k,1200);
   raise exception 'Injected audit failure did not abort';
 exception when check_violation then
   get stacked diagnostics d=constraint_name;
   if d is distinct from 'ci_reject_cash_audit' then raise; end if;
 end;
 if exists(select 1 from public.payment_transactions) or exists(select 1 from public.payment_allocations) then raise exception 'Audit failure left partial payment'; end if;
 if (public.preview_cash_payment(ia,sa,array[oa])->>'total_amount')::numeric<>1200 then raise exception 'Failed payment consumed obligation'; end if;
 perform set_config('payval.retry',k::text,true);
end $$;
reset role;
do $$ begin
 if exists(select 1 from public.payment_transactions) or exists(select 1 from public.payment_allocations) or exists(select 1 from public.audit_events where action='RECORD_CASH_PAYMENT') then raise exception 'Failed request left ledger or audit'; end if;
end $$;
alter table public.audit_events drop constraint ci_reject_cash_audit;
set local role authenticated;
do $$
declare ia uuid:=current_setting('payval.ia')::uuid; sa uuid:=current_setting('payval.sa')::uuid;
 oa uuid:=current_setting('payval.oa')::uuid; oa2 uuid:=current_setting('payval.oa2')::uuid; k uuid:=current_setting('payval.retry')::uuid; res jsonb; replay jsonb; d text;
begin
 res:=public.record_cash_payment(ia,sa,array[oa],k,1200);
 if res->>'status'<>'CREATED' then raise exception 'Failed key not safely reusable'; end if;
 begin perform public.preview_cash_payment(ia,sa,array[oa,oa2]); raise exception 'Mixed paid/unpaid quote accepted'; exception when unique_violation then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'OBLIGATION_ALREADY_SETTLED' then raise; end if; end;
 begin perform public.record_cash_payment(ia,sa,array[oa,oa2],gen_random_uuid(),3200); raise exception 'Mixed paid/unpaid payment accepted'; exception when unique_violation then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'OBLIGATION_ALREADY_SETTLED' then raise; end if; end;
 if (public.preview_cash_payment(ia,sa,array[oa2])->>'total_amount')::numeric<>2000 then raise exception 'Unpaid item lost'; end if;
 replay:=public.record_cash_payment(ia,sa,array[oa],k,1200);
 if replay->>'status'<>'EXISTING' or replay->'transaction' is distinct from res->'transaction' or replay->'allocations' is distinct from res->'allocations' then raise exception 'Replay lost after settlement'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('payval.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('payval.staff'),'role','authenticated','session_id',current_setting('payval.ss'),'is_anonymous',false)::text,true);
 if (public.preview_cash_payment(ia,sa,array[oa2])->>'total_amount')::numeric<>2000 then raise exception 'Delegated quote failed'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('payval.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('payval.restricted'),'role','authenticated','session_id',current_setting('payval.rs'),'is_anonymous',false)::text,true);
 begin perform public.preview_cash_payment(ia,sa,array[oa2]); raise exception 'Restricted staff accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
set constraints all immediate;
do $$ begin
 if (select count(*) from public.payment_transactions)<>1 or (select count(*) from public.payment_allocations)<>1 or (select sum(amount) from public.payment_allocations)<>1200 or (select count(*) from public.audit_events where action='RECORD_CASH_PAYMENT')<>1 then raise exception 'Unexpected final ledger'; end if;
 if has_function_privilege('anon','public.preview_cash_payment(uuid,uuid,uuid[])','EXECUTE') or has_function_privilege('anon','app_private.preview_cash_payment(uuid,uuid,uuid[])','EXECUTE') or has_function_privilege('authenticated','app_private.validate_cash_selection(uuid,uuid,uuid[])','EXECUTE') or (select prosecdef from pg_proc where oid='public.preview_cash_payment(uuid,uuid,uuid[])'::regprocedure) then raise exception 'Unexpected preview grants'; end if;
end $$;
select 'PAY-03.4 settlement validation assertions completed' as test_result;
rollback;
