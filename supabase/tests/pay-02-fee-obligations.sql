-- PAY-02.2 isolated rollback-only schema assertions.
begin;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; staff uuid:=gen_random_uuid(); ia uuid; ib uuid; ma uuid; ms uuid; c uuid; c2 uuid; st uuid; f uuid; f2 uuid; o uuid; m date:=date '2028-02-01'; ds date[]:=array[date '2028-02-02',date '2028-02-09',date '2028-02-16',date '2028-02-23']; es date[]:=array[date '2028-02-02',date '2028-02-09']; p uuid; other_p uuid; snapshot public.fee_obligations%rowtype;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 insert into auth.users(id,email,email_confirmed_at) values(staff,'pay-obligation@example.invalid',now());
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('PAY-'||gen_random_uuid(),'Synthetic fee A','Synthetic','a@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('PAY-'||gen_random_uuid(),'Synthetic fee B','Synthetic','b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,a,'OWNER_ADMIN','ACTIVE',now()) returning id into ma;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,staff,'ADMIN_STAFF','ACTIVE',now()) returning id into ms;
 insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,ms,'PAYMENT_RECORD',ma);
 insert into public.classes(institute_id,class_code,name,subject) values(ia,'PAY-OB','Synthetic class','Math') returning id into c;
 insert into public.classes(institute_id,class_code,name,subject) values(ia,'PAY-OTHER','Other class','Math') returning id into c2;
 insert into public.students(institute_id,student_code,full_name) values(ia,'PAY-OB','Synthetic student') returning id into st;
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,created_by_membership_id)
 values(ia,c,2000,'MONTHLY','{"day":31}',m,ma) returning id into f;
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,created_by_membership_id)
 values(ia,c2,2000,'MONTHLY','{"day":31}',m,ma) returning id into f2;
 insert into public.monthly_fee_policies(institute_id,class_id,effective_from,mode,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,created_by_membership_id)
 values(ia,null,m,'CUSTOM',true,50,75,ma) returning id into p;
 insert into public.monthly_fee_policies(institute_id,class_id,effective_from,mode,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,created_by_membership_id)
 values(ia,c2,m,'CUSTOM',true,50,75,ma) returning id into other_p;
 insert into public.fee_obligations(institute_id,class_id,student_id,period_start,period_end,fee_setting_id,policy_id,policy_source,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,scheduled_dates,eligible_dates,scheduled_days,eligible_days,rate_percent,base_amount,amount,due_date,created_by_membership_id)
 values(ia,c,st,m,date '2028-03-01',f,p,'INSTITUTE',true,50,75,ds,es,4,2,75,2000,1500,date '2028-02-29',ma) returning id into o;
 select * into snapshot from public.fee_obligations where id=o;
 begin insert into public.fee_obligations select (jsonb_populate_record(snapshot,jsonb_build_object('id',gen_random_uuid()))).*; raise exception 'Duplicate allowed'; exception when unique_violation then null; end;
 begin insert into public.fee_obligations select (jsonb_populate_record(snapshot,jsonb_build_object('id',gen_random_uuid(),'amount',1499))).*; raise exception 'Wrong amount allowed'; exception when check_violation then null; end;
 begin insert into public.fee_obligations select (jsonb_populate_record(snapshot,jsonb_build_object('id',gen_random_uuid(),'fee_setting_id',f2))).*; raise exception 'Wrong class fee setting allowed'; exception when invalid_parameter_value then null; end;
 begin insert into public.fee_obligations select (jsonb_populate_record(snapshot,jsonb_build_object('id',gen_random_uuid(),'policy_id',other_p,'policy_source','CLASS'))).*; raise exception 'Wrong class policy allowed'; exception when invalid_parameter_value then null; end;
 begin insert into public.fee_obligations select (jsonb_populate_record(snapshot,jsonb_build_object('id',gen_random_uuid(),'eligible_dates',array[es[1],es[1]]))).*; raise exception 'Duplicate dates allowed'; exception when invalid_parameter_value then null; end;
 begin insert into public.fee_obligations select (jsonb_populate_record(snapshot,jsonb_build_object('id',gen_random_uuid(),'due_date','2028-02-28'))).*; raise exception 'Wrong due date allowed'; exception when invalid_parameter_value then null; end;
 begin update public.fee_obligations set amount=1000 where id=o; raise exception 'Update allowed'; exception when object_not_in_prerequisite_state then null; end;
 begin delete from public.fee_obligations where id=o; raise exception 'Delete allowed'; exception when object_not_in_prerequisite_state then null; end;
 insert into public.monthly_fee_policies(institute_id,effective_from,mode,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,created_by_membership_id)
 values(ia,date '2028-03-01','CUSTOM',true,50,90,ma);
 if (select amount from public.fee_obligations where id=o)<>1500 then raise exception 'Historical amount changed'; end if;
 perform set_config('payob.ia',ia::text,true); perform set_config('payob.ib',ib::text,true); perform set_config('payob.staff',staff::text,true); perform set_config('payob.ms',ms::text,true);
end $$;
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','is_anonymous',false)::text,true);
 if (select count(*) from public.fee_obligations)<>1 then raise exception 'Owner read failed'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('payob.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('payob.staff'),'role','authenticated','is_anonymous',false)::text,true);
 if (select count(*) from public.fee_obligations)<>1 then raise exception 'Delegated read failed'; end if;
 begin update public.fee_obligations set amount=0; raise exception 'Client write allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
delete from public.membership_permissions where membership_id=current_setting('payob.ms')::uuid and permission_code='PAYMENT_RECORD';
set local role authenticated;
do $$ begin
 if exists(select 1 from public.fee_obligations) then raise exception 'Revoked permission read allowed'; end if;
end $$;
reset role;
do $$ begin
 if not (select relrowsecurity from pg_class where oid='public.fee_obligations'::regclass) or has_table_privilege('anon','public.fee_obligations','SELECT') or has_table_privilege('authenticated','public.fee_obligations','INSERT') or has_table_privilege('authenticated','public.fee_obligations','UPDATE') or has_table_privilege('authenticated','public.fee_obligations','DELETE') then raise exception 'Unexpected obligation grants'; end if;
end $$;
select 'PAY-02.2 fee obligation assertions completed' as test_result;
rollback;
