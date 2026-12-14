-- PAY-03.3 rollback-only cash recording RPC tests.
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
 perform set_config('payrpc.ia',ia::text,true); perform set_config('payrpc.ib',ib::text,true);
 perform set_config('payrpc.sa',sa::text,true); perform set_config('payrpc.sa2',sa2::text,true); perform set_config('payrpc.sb',sb::text,true);
 perform set_config('payrpc.oa',oa::text,true); perform set_config('payrpc.oa2',oa2::text,true); perform set_config('payrpc.oa3',oa3::text,true); perform set_config('payrpc.ob',ob::text,true); perform set_config('payrpc.oz',oz::text,true);
 perform set_config('payrpc.ma',ma::text,true); perform set_config('payrpc.ms',ms::text,true);
 perform set_config('payrpc.staff',staff::text,true); perform set_config('payrpc.restricted',restricted::text,true); perform set_config('payrpc.ownerb',owner_b::text,true);
 perform set_config('payrpc.ss',(select id::text from auth.sessions where user_id=staff limit 1),true);
 perform set_config('payrpc.rs',(select id::text from auth.sessions where user_id=restricted limit 1),true);
 perform set_config('payrpc.bs',(select id::text from auth.sessions where user_id=owner_b limit 1),true);
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('payrpc.ia')::uuid; ib uuid:=current_setting('payrpc.ib')::uuid;
 sa uuid:=current_setting('payrpc.sa')::uuid; sa2 uuid:=current_setting('payrpc.sa2')::uuid; sb uuid:=current_setting('payrpc.sb')::uuid;
 oa uuid:=current_setting('payrpc.oa')::uuid; oa2 uuid:=current_setting('payrpc.oa2')::uuid; oa3 uuid:=current_setting('payrpc.oa3')::uuid; ob uuid:=current_setting('payrpc.ob')::uuid; oz uuid:=current_setting('payrpc.oz')::uuid;
 k uuid:=gen_random_uuid(); k2 uuid:=gen_random_uuid(); res jsonb; replay jsonb; d text; wrong numeric;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 foreach wrong in array array[3199::numeric,3201::numeric] loop
   begin perform public.record_cash_payment(ia,sa,array[oa,oa2],gen_random_uuid(),wrong); raise exception 'Incorrect cash total accepted';
   exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'PAYMENT_AMOUNT_MISMATCH' then raise; end if; end;
 end loop;
 begin perform public.record_cash_payment(ia,sa,array[oa,oa],gen_random_uuid(),2400); raise exception 'Duplicate selection accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.record_cash_payment(ia,sa,array[]::uuid[],gen_random_uuid(),1); raise exception 'Empty selection accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.record_cash_payment(ia,sa,array[oa,null::uuid],gen_random_uuid(),1200); raise exception 'Null selection accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.record_cash_payment(ia,sa,array[oa,oa3],gen_random_uuid(),3200); raise exception 'Other student accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.record_cash_payment(ia,sa,array[ob],gen_random_uuid(),9000); raise exception 'Foreign obligation accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.record_cash_payment(ia,sa,array[oz],gen_random_uuid(),1); raise exception 'Zero obligation accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.record_cash_payment(ia,sa,array[oa],gen_random_uuid(),1200.001); raise exception 'Fractional cents accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.record_cash_payment(ia,sa,array[oa],gen_random_uuid(),'NaN'::numeric); raise exception 'NaN accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.record_cash_payment(ib,sb,array[ob],gen_random_uuid(),9000); raise exception 'Foreign institute accepted'; exception when insufficient_privilege then null; end;
 if exists(select 1 from public.payment_transactions) then raise exception 'Rejected request persisted header'; end if;
 res:=public.record_cash_payment(ia,sa,array[oa,oa2],k,3200,' Synthetic reference ');
 if res->>'status'<>'CREATED' or (res->'transaction'->>'amount')::numeric<>3200 or jsonb_array_length(res->'allocations')<>2
 or res->'transaction'->>'collected_by_membership_id'<>current_setting('payrpc.ma') or res->'transaction'->>'external_reference'<>'Synthetic reference' or res->'transaction'->>'receipt_number' not like 'RCPT-%' then raise exception 'Incorrect payment response %',res; end if;
 replay:=public.record_cash_payment(ia,sa,array[oa2,oa],k,3200,'Synthetic reference');
 if replay->>'status'<>'EXISTING' or replay->'transaction' is distinct from res->'transaction' or replay->'allocations' is distinct from res->'allocations' then raise exception 'Replay changed result'; end if;
 begin perform public.record_cash_payment(ia,sa,array[oa],k,1200,'Synthetic reference'); raise exception 'Request conflict accepted'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'PAYMENT_REQUEST_CONFLICT' then raise; end if; end;
 begin perform public.record_cash_payment(ia,sa,array[oa,oa2],k,3200,'Changed'); raise exception 'Reference conflict accepted'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'PAYMENT_REQUEST_CONFLICT' then raise; end if; end;
 begin perform public.record_cash_payment(ia,sa,array[oa],gen_random_uuid(),1200); raise exception 'Second settlement accepted'; exception when unique_violation then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'OBLIGATION_ALREADY_SETTLED' then raise; end if; end;
 perform set_config('request.jwt.claim.sub',current_setting('payrpc.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('payrpc.staff'),'role','authenticated','session_id',current_setting('payrpc.ss'),'is_anonymous',false)::text,true);
 begin perform public.record_cash_payment(ia,sa,array[oa,oa2],k,3200,'Synthetic reference'); raise exception 'Different actor replay accepted'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'PAYMENT_REQUEST_CONFLICT' then raise; end if; end;
 res:=public.record_cash_payment(ia,sa2,array[oa3],k2,2000);
 if res->>'status'<>'CREATED' or res->'transaction'->>'collected_by_membership_id'<>current_setting('payrpc.ms') then raise exception 'Delegated collector failed'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('payrpc.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('payrpc.restricted'),'role','authenticated','session_id',current_setting('payrpc.rs'),'is_anonymous',false)::text,true);
 begin perform public.record_cash_payment(ia,sa2,array[oa3],k2,2000); raise exception 'Restricted staff accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('payrpc.ownerb'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('payrpc.ownerb'),'role','authenticated','session_id',current_setting('payrpc.bs'),'is_anonymous',false)::text,true);
 res:=public.record_cash_payment(ib,sb,array[ob],k,9000);
 if res->>'status'<>'CREATED' then raise exception 'Cross-tenant key isolation failed'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('payrpc.ownerb'),'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.record_cash_payment(ib,sb,array[ob],k,9000); raise exception 'Invalid session replay accepted'; exception when insufficient_privilege then null; end;
 perform set_config('payrpc.k2',k2::text,true);
end $$;
reset role;
set constraints all immediate;
do $$ begin
 if (select count(*) from public.payment_transactions)<>3 or (select count(*) from public.payment_allocations)<>4 or (select sum(amount) from public.payment_transactions)<>14200 or (select sum(amount) from public.payment_allocations)<>14200 or (select count(*) from public.audit_events where action='RECORD_CASH_PAYMENT')<>3 then raise exception 'Atomic ledger or audit totals incorrect'; end if;
 if has_function_privilege('anon','public.record_cash_payment(uuid,uuid,uuid[],uuid,numeric,text)','EXECUTE') or has_function_privilege('anon','app_private.record_cash_payment(uuid,uuid,uuid[],uuid,numeric,text)','EXECUTE') or (select prosecdef from pg_proc where oid='public.record_cash_payment(uuid,uuid,uuid[],uuid,numeric,text)'::regprocedure) then raise exception 'Unexpected cash RPC grants'; end if;
end $$;
delete from public.membership_permissions where membership_id=current_setting('payrpc.ms')::uuid and permission_code='PAYMENT_RECORD';
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub',current_setting('payrpc.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('payrpc.staff'),'role','authenticated','session_id',current_setting('payrpc.ss'),'is_anonymous',false)::text,true);
 begin perform public.record_cash_payment(current_setting('payrpc.ia')::uuid,current_setting('payrpc.sa2')::uuid,array[current_setting('payrpc.oa3')::uuid],current_setting('payrpc.k2')::uuid,2000); raise exception 'Revoked staff replay accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
select 'PAY-03.3 cash recording assertions completed' as test_result;
rollback;
