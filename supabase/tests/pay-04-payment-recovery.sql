-- PAY-04.4 rollback-only payment recovery tests.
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
 perform set_config('recovery.ia',ia::text,true); perform set_config('recovery.ib',ib::text,true);
 perform set_config('recovery.sa',sa::text,true); perform set_config('recovery.sa2',sa2::text,true); perform set_config('recovery.sb',sb::text,true);
 perform set_config('recovery.oa',oa::text,true); perform set_config('recovery.oa2',oa2::text,true); perform set_config('recovery.oa3',oa3::text,true); perform set_config('recovery.ob',ob::text,true); perform set_config('recovery.oz',oz::text,true);
 perform set_config('recovery.ma',ma::text,true); perform set_config('recovery.ms',ms::text,true);
 perform set_config('recovery.staff',staff::text,true); perform set_config('recovery.restricted',restricted::text,true); perform set_config('recovery.ownerb',owner_b::text,true);
 perform set_config('recovery.ss',(select id::text from auth.sessions where user_id=staff limit 1),true);
 perform set_config('recovery.rs',(select id::text from auth.sessions where user_id=restricted limit 1),true);
 perform set_config('recovery.bs',(select id::text from auth.sessions where user_id=owner_b limit 1),true);
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('recovery.ia')::uuid; ib uuid:=current_setting('recovery.ib')::uuid;
 sa uuid:=current_setting('recovery.sa')::uuid; sa2 uuid:=current_setting('recovery.sa2')::uuid; sb uuid:=current_setting('recovery.sb')::uuid;
 oa uuid:=current_setting('recovery.oa')::uuid; oa2 uuid:=current_setting('recovery.oa2')::uuid; oa3 uuid:=current_setting('recovery.oa3')::uuid; ob uuid:=current_setting('recovery.ob')::uuid;
 k uuid:=gen_random_uuid(); k2 uuid:=gen_random_uuid(); missing uuid:=gen_random_uuid(); res jsonb; recovered jsonb; d text;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 res:=public.recover_cash_payment(ia,sa,array[oa,oa2],k,3200,'Recovery fixture');
 if res is distinct from '{"status":"NOT_FOUND","transaction":null,"allocations":[]}'::jsonb then raise exception 'Unexpected missing result %',res; end if;
 if exists(select 1 from public.payment_transactions) or exists(select 1 from public.payment_allocations) then raise exception 'Missing recovery created payment'; end if;
 res:=public.record_cash_payment(ia,sa,array[oa,oa2],k,3200,' Recovery fixture ');
 if res->>'status'<>'CREATED' then raise exception 'Fixture payment failed'; end if;
 recovered:=public.recover_cash_payment(ia,sa,array[oa2,oa],k,3200,'Recovery fixture');
 if recovered->>'status'<>'COMMITTED' or recovered->'transaction' is distinct from res->'transaction' or recovered->'allocations' is distinct from res->'allocations' then raise exception 'Recovery does not match payment'; end if;
 if recovered is distinct from public.recover_cash_payment(ia,sa,array[oa,oa2],k,3200,'Recovery fixture') then raise exception 'Repeated recovery changed result'; end if;
 if public.recover_cash_payment(ia,sa,array[oa],missing,1200)->>'status'<>'NOT_FOUND' then raise exception 'Unknown key was inferred from settled obligation'; end if;
 begin perform public.recover_cash_payment(ia,sa,array[oa],k,1200,'Recovery fixture'); raise exception 'Changed selection accepted'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'PAYMENT_REQUEST_CONFLICT' then raise; end if; end;
 begin perform public.recover_cash_payment(ia,sa,array[oa,oa2],k,3201,'Recovery fixture'); raise exception 'Changed amount accepted'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'PAYMENT_REQUEST_CONFLICT' then raise; end if; end;
 begin perform public.recover_cash_payment(ia,sa,array[oa,oa2],k,3200,'Changed'); raise exception 'Changed reference accepted'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'PAYMENT_REQUEST_CONFLICT' then raise; end if; end;
 begin perform public.recover_cash_payment(ia,sa2,array[oa3],k,2000,'Recovery fixture'); raise exception 'Changed student accepted'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'PAYMENT_REQUEST_CONFLICT' then raise; end if; end;
 begin perform public.recover_cash_payment(ia,sa,array[oa,oa],k,2400); raise exception 'Duplicate IDs accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.recover_cash_payment(ia,sa,array[[oa,oa2],[oa,oa2]],k,3200); raise exception 'Multidimensional selection accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.recover_cash_payment(ia,sa,array[oa],null,1200); raise exception 'Null request key accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.recover_cash_payment(ia,sa,array[oa],missing,'NaN'::numeric); raise exception 'NaN accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.recover_cash_payment(ib,sb,array[ob],k,9000); raise exception 'Foreign tenant accepted'; exception when insufficient_privilege then null; end;
 if public.record_cash_payment(ia,sa,array[oa2,oa],k,3200,'Recovery fixture')->>'status'<>'EXISTING' then raise exception 'Recovery changed replay'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('recovery.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('recovery.staff'),'role','authenticated','session_id',current_setting('recovery.ss'),'is_anonymous',false)::text,true);
 begin perform public.recover_cash_payment(ia,sa,array[oa,oa2],k,3200,'Recovery fixture'); raise exception 'Other collector recovered key'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'PAYMENT_REQUEST_CONFLICT' then raise; end if; end;
 if public.recover_cash_payment(ia,sa2,array[oa3],k2,2000)->>'status'<>'NOT_FOUND' then raise exception 'Missing staff intent incorrect'; end if;
 res:=public.record_cash_payment(ia,sa2,array[oa3],k2,2000);
 recovered:=public.recover_cash_payment(ia,sa2,array[oa3],k2,2000);
 if recovered->>'status'<>'COMMITTED' or recovered->'transaction' is distinct from res->'transaction' then raise exception 'Staff recovery failed'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('recovery.staff'),'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.recover_cash_payment(ia,sa2,array[oa3],k2,2000); raise exception 'Invalid session recovered'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('recovery.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('recovery.restricted'),'role','authenticated','session_id',current_setting('recovery.rs'),'is_anonymous',false)::text,true);
 begin perform public.recover_cash_payment(ia,sa2,array[oa3],k2,2000); raise exception 'Restricted staff recovered'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('recovery.ownerb'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('recovery.ownerb'),'role','authenticated','session_id',current_setting('recovery.bs'),'is_anonymous',false)::text,true);
 if public.recover_cash_payment(ib,sb,array[ob],k,9000)->>'status'<>'NOT_FOUND' then raise exception 'Cross tenant key exposed'; end if;
 perform set_config('recovery.k2',k2::text,true);
end $$;
reset role;
set constraints all immediate;
do $$ begin
 if (select count(*) from public.payment_transactions)<>2 or (select count(*) from public.payment_allocations)<>3 or (select sum(amount) from public.payment_transactions)<>5200 or (select sum(amount) from public.payment_allocations)<>5200 or (select count(*) from public.audit_events where action='RECORD_CASH_PAYMENT')<>2 then raise exception 'Recovery changed ledger or audits'; end if;
 if has_function_privilege('anon','public.recover_cash_payment(uuid,uuid,uuid[],uuid,numeric,text)','EXECUTE') or has_function_privilege('anon','app_private.recover_cash_payment(uuid,uuid,uuid[],uuid,numeric,text)','EXECUTE') or not has_function_privilege('authenticated','public.recover_cash_payment(uuid,uuid,uuid[],uuid,numeric,text)','EXECUTE') or (select prosecdef from pg_proc where oid='public.recover_cash_payment(uuid,uuid,uuid[],uuid,numeric,text)'::regprocedure) then raise exception 'Unexpected recovery grants'; end if;
end $$;
delete from public.membership_permissions where membership_id=current_setting('recovery.ms')::uuid and permission_code='PAYMENT_RECORD';
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub',current_setting('recovery.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('recovery.staff'),'role','authenticated','session_id',current_setting('recovery.ss'),'is_anonymous',false)::text,true);
 begin perform public.recover_cash_payment(current_setting('recovery.ia')::uuid,current_setting('recovery.sa2')::uuid,array[current_setting('recovery.oa3')::uuid],current_setting('recovery.k2')::uuid,2000); raise exception 'Revoked staff recovered'; exception when insufficient_privilege then null; end;
end $$;
reset role;
select 'PAY-04.4 payment recovery assertions completed' as test_result;
rollback;
