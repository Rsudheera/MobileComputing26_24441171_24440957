-- CARD-02.1 rollback-only QR token foundation tests.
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
 perform set_config('cardtest.ia',ia::text,true); perform set_config('cardtest.ib',ib::text,true);
 perform set_config('cardtest.sa',sa::text,true); perform set_config('cardtest.sa2',sa2::text,true); perform set_config('cardtest.sb',sb::text,true);
 perform set_config('cardtest.oa',oa::text,true); perform set_config('cardtest.oa2',oa2::text,true); perform set_config('cardtest.oa3',oa3::text,true); perform set_config('cardtest.ob',ob::text,true); perform set_config('cardtest.oz',oz::text,true);
 perform set_config('cardtest.ma',ma::text,true); perform set_config('cardtest.ms',ms::text,true);
 perform set_config('cardtest.staff',staff::text,true); perform set_config('cardtest.restricted',restricted::text,true); perform set_config('cardtest.ownerb',owner_b::text,true);
 perform set_config('cardtest.ss',(select id::text from auth.sessions where user_id=staff limit 1),true);
 perform set_config('cardtest.rs',(select id::text from auth.sessions where user_id=restricted limit 1),true);
 perform set_config('cardtest.bs',(select id::text from auth.sessions where user_id=owner_b limit 1),true);
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('cardtest.ia')::uuid; sa uuid:=current_setting('cardtest.sa')::uuid;
 oa uuid:=current_setting('cardtest.oa')::uuid; res jsonb;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 res:=public.record_cash_payment(ia,sa,array[oa],gen_random_uuid(),1200);
 if res->>'status'<>'CREATED' then raise exception 'Paid fixture failed'; end if;
 begin perform app_private.generate_class_card_token(); raise exception 'Client token generation allowed'; exception when insufficient_privilege then null; end;
 begin perform 1 from app_private.class_card_tokens; raise exception 'Client token table read allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
set constraints all immediate;
do $$
declare ia uuid:=current_setting('cardtest.ia')::uuid; ib uuid:=current_setting('cardtest.ib')::uuid; ma uuid:=current_setting('cardtest.ma')::uuid; oa uuid:=current_setting('cardtest.oa')::uuid; oa2 uuid:=current_setting('cardtest.oa2')::uuid; oz uuid:=current_setting('cardtest.oz')::uuid; ob uuid:=current_setting('cardtest.ob')::uuid; cid uuid; token text; digest bytea; n integer; distinct_n integer;
begin
 select count(*),count(distinct t) into n,distinct_n from (select app_private.generate_class_card_token() as t from generate_series(1,128)) x where t ~ '^[0-9a-f]{64}$';
 if n<>128 or distinct_n<>128 then raise exception 'Token sample malformed or duplicate'; end if;
 token:=app_private.generate_class_card_token(); digest:=app_private.class_card_token_digest(token);
 if octet_length(digest)<>32 or digest is distinct from sha256(convert_to(token,'UTF8')) then raise exception 'Token digest incorrect'; end if;
 if app_private.class_card_token_digest(app_private.generate_class_card_token())=digest then raise exception 'Unexpected digest collision'; end if;
 begin perform app_private.class_card_token_digest('not-a-token'); raise exception 'Malformed token accepted'; exception when invalid_parameter_value then null; end;
 begin perform app_private.class_card_token_digest(null); raise exception 'Null token accepted'; exception when invalid_parameter_value then null; end;
 begin perform app_private.class_card_token_digest(repeat('a',65)); raise exception 'Oversized token accepted'; exception when invalid_parameter_value then null; end;
 insert into app_private.class_card_tokens(institute_id,obligation_id,token_digest,issued_by_membership_id) values(ia,oa,digest,ma) returning id into cid;
 begin insert into app_private.class_card_tokens(institute_id,obligation_id,token_digest,issued_by_membership_id) values(ia,oa2,app_private.class_card_token_digest(app_private.generate_class_card_token()),ma); raise exception 'Unpaid card accepted'; exception when foreign_key_violation then null; end;
 begin insert into app_private.class_card_tokens(institute_id,obligation_id,token_digest,issued_by_membership_id) values(ia,oz,app_private.class_card_token_digest(app_private.generate_class_card_token()),ma); raise exception 'Zero-fee card accepted without policy'; exception when foreign_key_violation then null; end;
 begin insert into app_private.class_card_tokens(institute_id,obligation_id,token_digest,issued_by_membership_id) values(ib,oa,app_private.class_card_token_digest(app_private.generate_class_card_token()),ma); raise exception 'Foreign paid obligation accepted'; exception when foreign_key_violation then null; end;
 begin insert into app_private.class_card_tokens(institute_id,obligation_id,token_digest,issued_by_membership_id) values(ia,ob,app_private.class_card_token_digest(app_private.generate_class_card_token()),ma); raise exception 'Foreign obligation accepted'; exception when foreign_key_violation then null; end;
 begin insert into app_private.class_card_tokens(institute_id,obligation_id,token_digest,issued_by_membership_id) values(ia,oa,app_private.class_card_token_digest(app_private.generate_class_card_token()),ma); raise exception 'Duplicate card accepted'; exception when unique_violation then null; end;
 begin insert into app_private.class_card_tokens(institute_id,obligation_id,token_digest,issued_by_membership_id) values(ia,oa,decode('ff','hex'),ma); raise exception 'Malformed digest accepted'; exception when check_violation then null; end;
 begin update app_private.class_card_tokens set issued_at=now() where id=cid; raise exception 'Card update allowed'; exception when object_not_in_prerequisite_state then null; end;
 begin delete from app_private.class_card_tokens where id=cid; raise exception 'Card deletion allowed'; exception when object_not_in_prerequisite_state then null; end;
 begin truncate app_private.class_card_tokens; raise exception 'Card truncate allowed'; exception when object_not_in_prerequisite_state then null; end;
 if (select count(*) from app_private.class_card_tokens)<>1 or (select count(*) from public.payment_transactions)<>1 or (select count(*) from public.payment_allocations)<>1 or (select count(*) from public.audit_events where action='RECORD_CASH_PAYMENT')<>1 then raise exception 'Unexpected token or ledger state'; end if;
 if not (select relrowsecurity from pg_class where oid='app_private.class_card_tokens'::regclass) or has_table_privilege('authenticated','app_private.class_card_tokens','SELECT') or has_table_privilege('anon','app_private.class_card_tokens','SELECT') or has_table_privilege('authenticated','app_private.class_card_tokens','INSERT') or has_table_privilege('authenticated','app_private.class_card_tokens','UPDATE') or has_table_privilege('authenticated','app_private.class_card_tokens','DELETE') or has_function_privilege('authenticated','app_private.generate_class_card_token()','EXECUTE') or has_function_privilege('anon','app_private.generate_class_card_token()','EXECUTE') or has_function_privilege('authenticated','app_private.class_card_token_digest(text)','EXECUTE') or has_function_privilege('anon','app_private.class_card_token_digest(text)','EXECUTE') then raise exception 'Unexpected token access'; end if;
end $$;
select 'CARD-02.1 private token foundation assertions completed' as test_result;
rollback;
