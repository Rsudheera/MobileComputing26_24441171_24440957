-- PAY-04 independent-session fixtures, committed only in disposable clone.
begin;
do $$
declare owner_a uuid:='00000000-0000-0000-0000-000000000001'; owner_b uuid:=gen_random_uuid(); staff uuid:=gen_random_uuid(); restricted uuid:=gen_random_uuid();
 ia uuid; ib uuid; ma uuid; mb uuid; ms uuid; mr uuid; sa uuid; sa2 uuid; sb uuid; ca uuid; ca2 uuid; cz uuid; cb uuid; fa uuid; fa2 uuid; fz uuid; fb uuid; pol uuid;
 oa uuid; oa2 uuid; oa3 uuid; ob uuid; oz uuid; tx uuid; txb uuid; bad uuid; al uuid; m date:=date '2028-02-01'; d date[]:=array[date '2028-02-02',date '2028-02-09']; x record;
begin
 if current_database()<>'pay04_ci' then raise exception 'CI only'; end if;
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
 -- Extra immutable obligations for independent race cases.
 for x in select generate_series(date '2028-03-01',date '2028-06-01',interval '1 month')::date as p loop
   insert into public.fee_obligations(institute_id,class_id,student_id,period_start,period_end,fee_setting_id,policy_id,policy_source,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,scheduled_dates,eligible_dates,scheduled_days,eligible_days,rate_percent,base_amount,amount,due_date,created_by_membership_id)
   values(ia,ca,sa,x.p,(x.p+interval '1 month')::date,fa,null,'SYSTEM_DEFAULT',true,50,60,array[x.p+1,x.p+8],array[x.p+1,x.p+8],2,2,100,2000,2000,(x.p+interval '1 month')::date-1,ma);
 end loop;
end $$;
commit;
