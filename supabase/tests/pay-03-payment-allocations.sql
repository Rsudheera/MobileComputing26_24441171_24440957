-- PAY-03.2 rollback-only settlement constraint tests.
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
 -- Force deferred checks at the boundary in this rollback-only test.
 begin
   insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount) values(ia,sa,ma,gen_random_uuid(),3200);
   set constraints all immediate;
   raise exception 'Unallocated header accepted';
 exception when check_violation then null; end;
 set constraints all deferred;
 for x in select * from (values(1999::numeric),(2001::numeric)) as v(total) loop
   begin
     insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount) values(ia,sa2,ma,gen_random_uuid(),x.total) returning id into bad;
     insert into public.payment_allocations(institute_id,student_id,transaction_id,obligation_id,amount) values(ia,sa2,bad,oa3,2000);
     set constraints all immediate;
     raise exception 'Mismatched sum accepted';
   exception when check_violation then null; end;
   set constraints all deferred;
 end loop;
 -- Failed scenarios leave no headers or items.
 if exists(select 1 from public.payment_transactions) or exists(select 1 from public.payment_allocations) then raise exception 'Rejected transaction persisted'; end if;
 insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount) values(ia,sa,ms,gen_random_uuid(),3200) returning id into tx;
 begin insert into public.payment_allocations(institute_id,student_id,transaction_id,obligation_id,amount) values(ia,sa,tx,oa,1199); raise exception 'Partial allocation accepted'; exception when check_violation then null; end;
 begin insert into public.payment_allocations(institute_id,student_id,transaction_id,obligation_id,amount) values(ia,sa,tx,oa,1200.001); raise exception 'Fractional cent accepted'; exception when check_violation then null; end;
 begin insert into public.payment_allocations(institute_id,student_id,transaction_id,obligation_id,amount) values(ia,sa,tx,oz,1); raise exception 'Zero-fee cash allocation accepted'; exception when check_violation then null; end;
 begin insert into public.payment_allocations(institute_id,student_id,transaction_id,obligation_id,amount) values(ia,sa,tx,oa3,2000); raise exception 'Other student obligation accepted'; exception when foreign_key_violation then null; end;
 begin insert into public.payment_allocations(institute_id,student_id,transaction_id,obligation_id,amount) values(ia,sa2,tx,oa3,2000); raise exception 'Other student transaction accepted'; exception when foreign_key_violation then null; end;
 begin insert into public.payment_allocations(institute_id,student_id,transaction_id,obligation_id,amount) values(ia,sa,tx,ob,9000); raise exception 'Foreign obligation accepted'; exception when foreign_key_violation then null; end;
 insert into public.payment_allocations(institute_id,student_id,transaction_id,obligation_id,amount) values(ia,sa,tx,oa,1200) returning id into al;
 insert into public.payment_allocations(institute_id,student_id,transaction_id,obligation_id,amount) values(ia,sa,tx,oa2,2000);
 insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount) values(ib,sb,mb,gen_random_uuid(),9000) returning id into txb;
 insert into public.payment_allocations(institute_id,student_id,transaction_id,obligation_id,amount) values(ib,sb,txb,ob,9000);
 set constraints all immediate;
 set constraints all deferred;
 begin
   insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount) values(ia,sa,ma,gen_random_uuid(),1200) returning id into bad;
   insert into public.payment_allocations(institute_id,student_id,transaction_id,obligation_id,amount) values(ia,sa,bad,oa,1200);
   raise exception 'Duplicate settlement accepted';
 exception when unique_violation then null; end;
 begin update public.payment_allocations set amount=100 where id=al; raise exception 'Allocation update accepted'; exception when object_not_in_prerequisite_state then null; end;
 begin delete from public.payment_allocations where id=al; raise exception 'Allocation delete accepted'; exception when object_not_in_prerequisite_state then null; end;
 begin truncate public.payment_allocations; raise exception 'Allocation truncate accepted'; exception when object_not_in_prerequisite_state then null; end;
 if (select count(*) from public.payment_transactions)<>2 or (select count(*) from public.payment_allocations)<>3 or (select sum(amount) from public.payment_allocations where transaction_id=tx)<>3200 then raise exception 'Successful allocation totals incorrect'; end if;
 perform set_config('payalloc.ia',ia::text,true); perform set_config('payalloc.ib',ib::text,true); perform set_config('payalloc.staff',staff::text,true); perform set_config('payalloc.restricted',restricted::text,true); perform set_config('payalloc.ownerb',owner_b::text,true); perform set_config('payalloc.ms',ms::text,true);
end $$;
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','is_anonymous',false)::text,true);
 if (select count(*) from public.payment_allocations)<>2 or exists(select 1 from public.payment_allocations where institute_id=current_setting('payalloc.ib')::uuid) then raise exception 'Owner isolation failed'; end if;
 begin update public.payment_allocations set amount=0; raise exception 'Client update accepted'; exception when insufficient_privilege then null; end;
 begin delete from public.payment_allocations; raise exception 'Client delete accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('payalloc.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('payalloc.staff'),'role','authenticated','is_anonymous',false)::text,true);
 if (select count(*) from public.payment_allocations)<>2 then raise exception 'Delegated read failed'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('payalloc.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('payalloc.restricted'),'role','authenticated','is_anonymous',false)::text,true);
 if exists(select 1 from public.payment_allocations) then raise exception 'Restricted read accepted'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('payalloc.ownerb'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('payalloc.ownerb'),'role','authenticated','is_anonymous',false)::text,true);
 if (select count(*) from public.payment_allocations)<>1 then raise exception 'Foreign owner own read failed'; end if;
end $$;
reset role;
delete from public.membership_permissions where membership_id=current_setting('payalloc.ms')::uuid and permission_code='PAYMENT_RECORD';
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub',current_setting('payalloc.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('payalloc.staff'),'role','authenticated','is_anonymous',false)::text,true);
 if exists(select 1 from public.payment_allocations) then raise exception 'Revoked permission read accepted'; end if;
end $$;
reset role;
do $$ begin
 if not (select relrowsecurity from pg_class where oid='public.payment_allocations'::regclass) or has_table_privilege('anon','public.payment_allocations','SELECT') or has_table_privilege('authenticated','public.payment_allocations','INSERT') or has_table_privilege('authenticated','public.payment_allocations','UPDATE') or has_table_privilege('authenticated','public.payment_allocations','DELETE') or has_table_privilege('authenticated','public.payment_allocations','TRUNCATE') or has_function_privilege('authenticated','app_private.assert_payment_allocation_total()','EXECUTE') then raise exception 'Unexpected allocation grants'; end if;
end $$;
select 'PAY-03.2 allocation assertions completed' as test_result;
rollback;
