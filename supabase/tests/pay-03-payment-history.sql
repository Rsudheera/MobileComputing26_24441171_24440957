-- PAY-03.6 rollback-only payment history and receipt tests.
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
 perform set_config('ph.ia',ia::text,true); perform set_config('ph.ib',ib::text,true);
 perform set_config('ph.sa',sa::text,true); perform set_config('ph.sa2',sa2::text,true); perform set_config('ph.sb',sb::text,true);
 perform set_config('ph.oa',oa::text,true); perform set_config('ph.oa2',oa2::text,true); perform set_config('ph.oa3',oa3::text,true); perform set_config('ph.ob',ob::text,true); perform set_config('ph.oz',oz::text,true);
 perform set_config('ph.ma',ma::text,true); perform set_config('ph.ms',ms::text,true);
 perform set_config('ph.staff',staff::text,true); perform set_config('ph.restricted',restricted::text,true); perform set_config('ph.ownerb',owner_b::text,true);
 perform set_config('ph.ss',(select id::text from auth.sessions where user_id=staff limit 1),true);
 perform set_config('ph.rs',(select id::text from auth.sessions where user_id=restricted limit 1),true);
 perform set_config('ph.bs',(select id::text from auth.sessions where user_id=owner_b limit 1),true);
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('ph.ia')::uuid; ib uuid:=current_setting('ph.ib')::uuid;
 sa uuid:=current_setting('ph.sa')::uuid; sa2 uuid:=current_setting('ph.sa2')::uuid; sb uuid:=current_setting('ph.sb')::uuid;
 oa uuid:=current_setting('ph.oa')::uuid; oa2 uuid:=current_setting('ph.oa2')::uuid; oa3 uuid:=current_setting('ph.oa3')::uuid; ob uuid:=current_setting('ph.ob')::uuid;
 today date:=(now() at time zone 'Asia/Colombo')::date; lo text:=today::text; hi text:=(today+1)::text;
 res jsonb; detail jsonb; cur jsonb; first_id uuid; txa uuid; txs uuid; txb uuid; ra text; rb text; d text; j jsonb;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 res:=public.list_payment_transactions(ia,lo,hi);
 if res->'items'<>'[]'::jsonb or (res->'summary'->>'transaction_count')::int<>0 or (res->'summary'->>'collected_total')::numeric<>0 or res->'next_cursor'<>'null'::jsonb then raise exception 'Empty history incorrect %',res; end if;
 res:=public.record_cash_payment(ia,sa,array[oa,oa2],gen_random_uuid(),3200,'Synthetic reference');
 txa:=(res->'transaction'->>'id')::uuid; ra:=res->'transaction'->>'receipt_number';
 if res->>'status'<>'CREATED' then raise exception 'Owner fixture payment failed'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('ph.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('ph.staff'),'role','authenticated','session_id',current_setting('ph.ss'),'is_anonymous',false)::text,true);
 res:=public.record_cash_payment(ia,sa2,array[oa3],gen_random_uuid(),2000);
 txs:=(res->'transaction'->>'id')::uuid;
 if res->>'status'<>'CREATED' then raise exception 'Staff fixture payment failed'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('ph.ownerb'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('ph.ownerb'),'role','authenticated','session_id',current_setting('ph.bs'),'is_anonymous',false)::text,true);
 res:=public.record_cash_payment(ib,sb,array[ob],gen_random_uuid(),9000);
 txb:=(res->'transaction'->>'id')::uuid; rb:=res->'transaction'->>'receipt_number';
 if res->>'status'<>'CREATED' or (public.list_payment_transactions(ib,lo,hi)->'summary'->>'collected_total')::numeric<>9000 then raise exception 'Foreign tenant fixture failed'; end if;
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 res:=public.list_payment_transactions(ia,lo,hi,null,null,null,null,1);
 if res->>'timezone'<>'Asia/Colombo' or res->>'currency'<>'LKR' or (res->'summary'->>'transaction_count')::int<>2 or (res->'summary'->>'collected_total')::numeric<>5200 or jsonb_array_length(res->'items')<>1 or not (res->>'has_more')::boolean then raise exception 'History first page incorrect %',res; end if;
 j:=res->'items'->0; first_id:=(j->>'id')::uuid; cur:=res->'next_cursor';
 if j?'idempotency_key' or j?'email' or j?'phone' or (j->>'allocation_count')::int<>(case when first_id=txa then 2 else 1 end) then raise exception 'Unexpected history projection %',j; end if;
 res:=public.list_payment_transactions(ia,lo,hi,null,null,(cur->>'after_collected_at')::timestamptz,(cur->>'after_id')::uuid,1);
 if jsonb_array_length(res->'items')<>1 or (res->'items'->0->>'id')::uuid=first_id or (res->>'has_more')::boolean or res->'next_cursor'<>'null'::jsonb or (res->'summary'->>'collected_total')::numeric<>5200 then raise exception 'Tied timestamp pagination incorrect %',res; end if;
 if not ((first_id=txa and (res->'items'->0->>'id')::uuid=txs) or (first_id=txs and (res->'items'->0->>'id')::uuid=txa)) then raise exception 'Unexpected transaction IDs'; end if;
 res:=public.list_payment_transactions(ia,lo,hi,sa);
 if (res->'summary'->>'transaction_count')::int<>1 or (res->'summary'->>'collected_total')::numeric<>3200 then raise exception 'Student filter incorrect'; end if;
 res:=public.list_payment_transactions(ia,lo,hi,null,current_setting('ph.ms')::uuid);
 if (res->'summary'->>'transaction_count')::int<>1 or (res->'items'->0->>'id')::uuid<>txs or (res->'summary'->>'collected_total')::numeric<>2000 then raise exception 'Collector filter incorrect'; end if;
 if (public.list_payment_transactions(ia,(today-1)::text,lo)->'summary'->>'transaction_count')::int<>0 or (public.list_payment_transactions(ia,hi,(today+2)::text)->'summary'->>'transaction_count')::int<>0 then raise exception 'Local date range not half open'; end if;
 detail:=public.get_payment_details(ia,txa);
 if (detail->'transaction'->>'id')::uuid<>txa or detail->'transaction'->>'receipt_number'<>ra or detail->'transaction'?'idempotency_key' or detail->'student'?'phone' or detail->'student'?'email' or (detail->'student'->>'id')::uuid<>sa or jsonb_array_length(detail->'allocations')<>2 or (select sum((x->>'amount')::numeric) from jsonb_array_elements(detail->'allocations') x)<>3200 then raise exception 'Receipt detail incorrect %',detail; end if;
 if detail is distinct from public.get_payment_details(ia,null,' '||lower(ra)||' ') then raise exception 'Receipt normalization or lookup mismatch'; end if;
 if not exists(select 1 from jsonb_array_elements(detail->'allocations') x where (x->>'obligation_id')::uuid=oa and (x->>'amount')::numeric=1200) or not exists(select 1 from jsonb_array_elements(detail->'allocations') x where (x->>'obligation_id')::uuid=oa2 and (x->>'amount')::numeric=2000) then raise exception 'Allocation breakdown incorrect'; end if;
 begin perform public.get_payment_details(ia,txb); raise exception 'Foreign transaction exposed'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'PAYMENT_NOT_FOUND' then raise; end if; end;
 begin perform public.get_payment_details(ia,null,rb); raise exception 'Foreign receipt exposed'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'PAYMENT_NOT_FOUND' then raise; end if; end;
 begin perform public.get_payment_details(ia,gen_random_uuid()); raise exception 'Unknown transaction returned'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'PAYMENT_NOT_FOUND' then raise; end if; end;
 begin perform public.get_payment_details(ia,txa,ra); raise exception 'Ambiguous lookup accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.get_payment_details(ia,null,'RCPT-INVALID'); raise exception 'Invalid receipt accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.list_payment_transactions(ia,lo,hi,sb); raise exception 'Foreign student accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.list_payment_transactions(ia,lo,hi,null,null,null,null,101); raise exception 'Invalid limit accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.list_payment_transactions(ia,lo,hi,null,null,now(),null); raise exception 'Partial cursor accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.list_payment_transactions(ia,lo,(today+367)::text); raise exception 'Oversized range accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.list_payment_transactions(ib,lo,hi); raise exception 'Foreign tenant read accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('ph.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('ph.staff'),'role','authenticated','session_id',current_setting('ph.ss'),'is_anonymous',false)::text,true);
 if (public.list_payment_transactions(ia,lo,hi)->'summary'->>'collected_total')::numeric<>5200 or public.get_payment_details(ia,txa) is distinct from detail then raise exception 'Delegated history read failed'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('ph.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('ph.restricted'),'role','authenticated','session_id',current_setting('ph.rs'),'is_anonymous',false)::text,true);
 begin perform public.list_payment_transactions(ia,lo,hi); raise exception 'Restricted history allowed'; exception when insufficient_privilege then null; end;
 begin perform public.get_payment_details(ia,txa); raise exception 'Restricted receipt allowed'; exception when insufficient_privilege then null; end;
 perform set_config('ph.txa',txa::text,true);
end $$;
reset role;
set constraints all immediate;
update public.students set active=false where id=current_setting('ph.sa')::uuid;
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 if (public.get_payment_details(current_setting('ph.ia')::uuid,current_setting('ph.txa')::uuid)->'student'->>'active')::boolean is distinct from false then raise exception 'Archived student history lost'; end if;
end $$;
reset role;
delete from public.membership_permissions where membership_id=current_setting('ph.ms')::uuid and permission_code='PAYMENT_RECORD';
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub',current_setting('ph.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('ph.staff'),'role','authenticated','session_id',current_setting('ph.ss'),'is_anonymous',false)::text,true);
 begin perform public.get_payment_details(current_setting('ph.ia')::uuid,current_setting('ph.txa')::uuid); raise exception 'Revoked receipt access allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if (select count(*) from public.payment_transactions)<>3 or (select count(*) from public.payment_allocations)<>4 or (select sum(amount) from public.payment_transactions)<>14200 or (select count(*) from public.audit_events where action='RECORD_CASH_PAYMENT')<>3 then raise exception 'Read operation changed ledger'; end if;
 if has_function_privilege('anon','public.list_payment_transactions(uuid,text,text,uuid,uuid,timestamptz,uuid,integer)','EXECUTE') or has_function_privilege('anon','public.get_payment_details(uuid,uuid,text)','EXECUTE') or has_function_privilege('anon','app_private.list_payment_transactions(uuid,text,text,uuid,uuid,timestamptz,uuid,integer)','EXECUTE') or has_function_privilege('anon','app_private.get_payment_details(uuid,uuid,text)','EXECUTE') or exists(select 1 from pg_proc where oid in ('public.list_payment_transactions(uuid,text,text,uuid,uuid,timestamptz,uuid,integer)'::regprocedure,'public.get_payment_details(uuid,uuid,text)'::regprocedure) and prosecdef) then raise exception 'Unexpected history grants'; end if;
end $$;
select 'PAY-03.6 payment history assertions completed' as test_result;
rollback;
