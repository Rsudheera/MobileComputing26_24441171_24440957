-- PAY-03.1 rollback-only schema tests; no real payment or allocation.
begin;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; staff uuid:=gen_random_uuid(); restricted uuid:=gen_random_uuid(); other uuid:=gen_random_uuid(); ia uuid; ib uuid; ma uuid; ms uuid; mr uuid; mb uuid; st uuid; sb uuid; k uuid:=gen_random_uuid(); p public.payment_transactions%rowtype; q public.payment_transactions%rowtype;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 insert into auth.users(id,email,email_confirmed_at) values(staff,'pay-header-staff@example.invalid',now()),(restricted,'pay-header-restricted@example.invalid',now()),(other,'pay-header-other@example.invalid',now());
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('PAY-'||gen_random_uuid(),'Header A','Synthetic','a@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('PAY-'||gen_random_uuid(),'Header B','Synthetic','b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,a,'OWNER_ADMIN','ACTIVE',now()) returning id into ma;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,staff,'ADMIN_STAFF','ACTIVE',now()) returning id into ms;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,restricted,'ADMIN_STAFF','ACTIVE',now()) returning id into mr;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ib,other,'OWNER_ADMIN','ACTIVE',now()) returning id into mb;
 insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,ms,'PAYMENT_RECORD',ma);
 insert into public.students(institute_id,student_code,full_name) values(ia,'HEADER-A','Synthetic A') returning id into st;
 insert into public.students(institute_id,student_code,full_name) values(ib,'HEADER-B','Synthetic B') returning id into sb;
 insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount,external_reference)
 values(ia,st,ma,k,3200.25,'Synthetic cash reference') returning * into p;
 if p.receipt_number is distinct from 'RCPT-'||upper(replace(p.id::text,'-','')) or p.method<>'CASH' or p.currency<>'LKR' or p.amount<>3200.25 or p.collected_at<>p.recorded_at then raise exception 'Header defaults or decimal preservation incorrect'; end if;
 insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount)
 values(ia,st,ms,gen_random_uuid(),1200) returning * into q;
 if q.receipt_number=p.receipt_number or q.external_reference is not null then raise exception 'Receipt collision or optional reference invalid'; end if;
 insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount)
 values(ib,sb,mb,k,9000);
 begin insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount) values(ia,st,ma,k,1); raise exception 'Duplicate request key accepted'; exception when unique_violation then null; end;
 begin insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount) values(ia,sb,ma,gen_random_uuid(),1); raise exception 'Foreign student accepted'; exception when foreign_key_violation then null; end;
 begin insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount) values(ia,st,mb,gen_random_uuid(),1); raise exception 'Foreign collector accepted'; exception when insufficient_privilege then null; end;
 begin insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount) values(ia,st,mr,gen_random_uuid(),1); raise exception 'Restricted collector accepted'; exception when insufficient_privilege then null; end;
 begin insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount) values(ia,st,ma,gen_random_uuid(),0); raise exception 'Zero amount accepted'; exception when check_violation then null; end;
 begin insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount) values(ia,st,ma,gen_random_uuid(),-1); raise exception 'Negative amount accepted'; exception when check_violation then null; end;
 begin insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount) values(ia,st,ma,gen_random_uuid(),1.001); raise exception 'Fractional cent silently rounded'; exception when check_violation then null; end;
 begin insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount) values(ia,st,ma,gen_random_uuid(),'NaN'::numeric); raise exception 'NaN accepted'; exception when check_violation then null; end;
 begin insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount,method) values(ia,st,ma,gen_random_uuid(),1,'CARD'); raise exception 'Noncash method accepted'; exception when check_violation then null; end;
 begin insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount,currency) values(ia,st,ma,gen_random_uuid(),1,'USD'); raise exception 'Wrong currency accepted'; exception when check_violation then null; end;
 begin insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount,external_reference) values(ia,st,ma,gen_random_uuid(),1,' '); raise exception 'Blank external reference accepted'; exception when check_violation then null; end;
 begin insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount,collected_at) values(ia,st,ma,gen_random_uuid(),1,now()+interval '1 day'); raise exception 'Future collection date accepted'; exception when check_violation then null; end;
 begin update public.payment_transactions set amount=1 where id=p.id; raise exception 'Immutable header changed'; exception when object_not_in_prerequisite_state then null; end;
 begin delete from public.payment_transactions where id=p.id; raise exception 'Immutable header deleted'; exception when object_not_in_prerequisite_state then null; end;
 begin truncate public.payment_transactions; raise exception 'Immutable header truncated'; exception when object_not_in_prerequisite_state then null; end;
 perform set_config('paytx.ia',ia::text,true); perform set_config('paytx.ib',ib::text,true); perform set_config('paytx.staff',staff::text,true); perform set_config('paytx.restricted',restricted::text,true); perform set_config('paytx.other',other::text,true); perform set_config('paytx.ms',ms::text,true); perform set_config('paytx.st',st::text,true); perform set_config('paytx.ma',ma::text,true);
end $$;
set local role authenticated;
do $$
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','is_anonymous',false)::text,true);
 if (select count(*) from public.payment_transactions)<>2 or exists(select 1 from public.payment_transactions where institute_id=current_setting('paytx.ib')::uuid) then raise exception 'Owner RLS isolation incorrect'; end if;
 begin insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount) values(current_setting('paytx.ia')::uuid,current_setting('paytx.st')::uuid,current_setting('paytx.ma')::uuid,gen_random_uuid(),1); raise exception 'Client insert allowed'; exception when insufficient_privilege then null; end;
 begin update public.payment_transactions set amount=0; raise exception 'Client update allowed'; exception when insufficient_privilege then null; end;
 begin delete from public.payment_transactions; raise exception 'Client delete allowed'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('paytx.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('paytx.staff'),'role','authenticated','is_anonymous',false)::text,true);
 if (select count(*) from public.payment_transactions)<>2 then raise exception 'Delegated staff read failed'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('paytx.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('paytx.restricted'),'role','authenticated','is_anonymous',false)::text,true);
 if exists(select 1 from public.payment_transactions) then raise exception 'Restricted staff read allowed'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('paytx.other'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('paytx.other'),'role','authenticated','is_anonymous',false)::text,true);
 if (select count(*) from public.payment_transactions)<>1 or exists(select 1 from public.payment_transactions where institute_id=current_setting('paytx.ia')::uuid) then raise exception 'Foreign owner RLS isolation incorrect'; end if;
end $$;
reset role;
delete from public.membership_permissions where membership_id=current_setting('paytx.ms')::uuid and permission_code='PAYMENT_RECORD';
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub',current_setting('paytx.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('paytx.staff'),'role','authenticated','is_anonymous',false)::text,true);
 if exists(select 1 from public.payment_transactions) then raise exception 'Revoked permission read allowed'; end if;
end $$;
reset role;
do $$ begin
 if not (select relrowsecurity from pg_class where oid='public.payment_transactions'::regclass)
 or has_table_privilege('anon','public.payment_transactions','SELECT')
 or has_table_privilege('authenticated','public.payment_transactions','INSERT')
 or has_table_privilege('authenticated','public.payment_transactions','UPDATE')
 or has_table_privilege('authenticated','public.payment_transactions','DELETE')
 or has_table_privilege('authenticated','public.payment_transactions','TRUNCATE')
 or has_function_privilege('authenticated','app_private.guard_payment_transaction_insert()','EXECUTE') then raise exception 'Unexpected payment grants'; end if;
end $$;
select 'PAY-03.1 payment transaction schema assertions completed' as test_result;
rollback;
