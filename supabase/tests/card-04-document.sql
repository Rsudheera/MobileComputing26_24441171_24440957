-- CARD-02.3 rollback-only authenticated lifecycle tests.
begin;
do $$
declare owner_a uuid:='00000000-0000-0000-0000-000000000001'; owner_b uuid:=gen_random_uuid(); staff uuid:=gen_random_uuid(); restricted uuid:=gen_random_uuid();
 ia uuid; ib uuid; ma uuid; mb uuid; ms uuid; mr uuid; sa uuid; sa2 uuid; sb uuid; ca uuid; ca2 uuid; cz uuid; cb uuid; fa uuid; fa2 uuid; fz uuid; fb uuid; pol uuid;
 oa uuid; oa2 uuid; oa3 uuid; ob uuid; oz uuid; tx uuid; txb uuid; bad uuid; al uuid; m date:=(date_trunc('month',now() at time zone 'Asia/Colombo')+interval '1 month')::date; d date[]:=array[m+1,m+8]; x record; teacher_a uuid; teacher_b uuid; past_m date:=(m-interval '2 months')::date; past_o uuid; past_card uuid;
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
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,created_by_membership_id) values(ia,ca,2000,'MONTHLY','{"day":31}',past_m,ma) returning id into fa;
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
 -- Separate historical positive obligation to test derived expiry.
 insert into public.fee_obligations(institute_id,class_id,student_id,period_start,period_end,fee_setting_id,policy_id,policy_source,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,scheduled_dates,eligible_dates,scheduled_days,eligible_days,rate_percent,base_amount,amount,due_date,created_by_membership_id)
 values(ia,ca,sa2,past_m,(past_m+interval '1 month')::date,fa,null,'SYSTEM_DEFAULT',true,50,60,array[past_m+1,past_m+8],array[past_m+1,past_m+8],2,2,100,2000,2000,(past_m+interval '1 month')::date-1,ma) returning id into past_o;
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
 values(ia,sa,ca,m,(m+interval '1 month')::date,ma),(ia,sa,ca2,m,(m+interval '1 month')::date,ma);
 insert into public.teachers(institute_id,teacher_code,full_name) values(ia,'CARD-A','Teacher Alpha') returning id into teacher_a;
 insert into public.teachers(institute_id,teacher_code,full_name) values(ia,'CARD-B','Teacher Beta') returning id into teacher_b;
 insert into public.class_teacher_assignments(institute_id,class_id,teacher_id,effective_from,effective_to)
 values(ia,ca,teacher_a,m,null),(ia,ca,teacher_b,m,null);
 insert into auth.sessions(id,user_id) values(gen_random_uuid(),staff),(gen_random_uuid(),restricted),(gen_random_uuid(),owner_b);
 perform set_config('lifecycle.past_o',past_o::text,true);
 perform set_config('lifecycle.ia',ia::text,true); perform set_config('lifecycle.ib',ib::text,true);
 perform set_config('lifecycle.sa',sa::text,true); perform set_config('lifecycle.sa2',sa2::text,true); perform set_config('lifecycle.sb',sb::text,true);
 perform set_config('lifecycle.oa',oa::text,true); perform set_config('lifecycle.oa2',oa2::text,true); perform set_config('lifecycle.oa3',oa3::text,true); perform set_config('lifecycle.ob',ob::text,true); perform set_config('lifecycle.oz',oz::text,true);
 perform set_config('lifecycle.ma',ma::text,true); perform set_config('lifecycle.ms',ms::text,true);
 perform set_config('lifecycle.staff',staff::text,true); perform set_config('lifecycle.restricted',restricted::text,true); perform set_config('lifecycle.ownerb',owner_b::text,true);
 perform set_config('lifecycle.ss',(select id::text from auth.sessions where user_id=staff limit 1),true);
 perform set_config('lifecycle.rs',(select id::text from auth.sessions where user_id=restricted limit 1),true);
 perform set_config('lifecycle.bs',(select id::text from auth.sessions where user_id=owner_b limit 1),true);
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('lifecycle.ia')::uuid; ib uuid:=current_setting('lifecycle.ib')::uuid;
 sa uuid:=current_setting('lifecycle.sa')::uuid; sa2 uuid:=current_setting('lifecycle.sa2')::uuid;
 oa uuid:=current_setting('lifecycle.oa')::uuid; oa2 uuid:=current_setting('lifecycle.oa2')::uuid; ob uuid:=current_setting('lifecycle.ob')::uuid;
 past_o uuid:=current_setting('lifecycle.past_o')::uuid; r jsonb; p jsonb; original jsonb; second jsonb; third jsonb; hist jsonb; c1 uuid; c2 uuid; c3 uuid; d text;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 hist:=public.get_class_card_history(ia,oa);
 if hist->'items'<>'[]'::jsonb or (hist->>'has_more')::boolean or hist->>'next_before_version' is not null then raise exception 'Empty history wrong'; end if;
 begin perform public.issue_class_card(ia,oa); raise exception 'Unpaid card issued'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_PAYMENT_REQUIRED' then raise; end if; end;
 p:=public.record_cash_payment(ia,sa,array[oa,oa2],gen_random_uuid(),3200);
 if p->>'status'<>'CREATED' then raise exception 'Fixture payment failed'; end if;
 original:=public.issue_class_card(ia,oa); c1:=(original->>'card_id')::uuid;
 if original->>'status'<>'CREATED' or original->>'card_status'<>'ACTIVE' or (original->>'version')::int<>1 or original->>'qr_token' is null or original->>'qr_token' !~ '^[0-9a-f]{64}$' or original->'teacher_names'<>'["Teacher Alpha","Teacher Beta"]'::jsonb then raise exception 'Initial card incorrect'; end if;
 r:=public.get_class_card_document(ia,c1,original->>'qr_token');
 if r->>'card_id'<>c1::text or r?'qr_token' or r?'token_digest' or r->'teacher_names'<>'["Teacher Alpha","Teacher Beta"]'::jsonb then raise exception 'Card projection incorrect'; end if;
 begin perform public.get_class_card_document(ia,c1,repeat('0',64)); raise exception 'Wrong token allowed'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_NOT_FOUND' then raise; end if; end;
 begin perform public.get_class_card_document(ib,c1,original->>'qr_token'); raise exception 'Foreign institute allowed'; exception when insufficient_privilege then null; end;
 begin perform public.record_class_card_share(ia,c1,original->>'qr_token',gen_random_uuid()); raise exception 'Unconfigured share allowed'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_RECIPIENT_UNAVAILABLE' then raise; end if; end;
 r:=public.issue_class_card(ia,oa);
 if r->>'status'<>'EXISTING' or (r->>'card_id')::uuid<>c1 or r->>'qr_token' is not null then raise exception 'Initial retry duplicated card'; end if;
 begin perform public.change_class_card(ia,c1,'REPLACE','ADMIN_CANCELLED'); raise exception 'Invalid replace reason accepted'; exception when invalid_parameter_value then null; end;
 second:=public.change_class_card(ia,c1,'REPLACE','LOST'); c2:=(second->>'card_id')::uuid;
 if second->>'status'<>'REPLACED' or second->>'card_status'<>'ACTIVE' or (second->>'version')::int<>2 or c2=c1 or (second->>'replaces_card_id')::uuid<>c1 or second->>'qr_token' is null or second->>'qr_token'=original->>'qr_token' then raise exception 'Replacement card incorrect'; end if;
 begin perform public.get_class_card_document(ia,c1,original->>'qr_token'); raise exception 'Replaced card document allowed'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_NOT_ACTIVE' then raise; end if; end;
 r:=public.change_class_card(ia,c1,'REPLACE','LOST');
 if r->>'status'<>'EXISTING' or (r->>'card_id')::uuid<>c2 or r->>'qr_token' is not null then raise exception 'Replacement retry rotated token'; end if;
 begin perform public.change_class_card(ia,c1,'REPLACE','COMPROMISED'); raise exception 'Conflicting stale replace accepted'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_NOT_ACTIVE' then raise; end if; end;
 third:=public.change_class_card(ia,c2,'REPLACE','DELIVERY_FAILED'); c3:=(third->>'card_id')::uuid;
 if third->>'status'<>'REPLACED' or third->>'card_status'<>'ACTIVE' or (third->>'version')::int<>3 or (third->>'replaces_card_id')::uuid<>c2 or third->>'qr_token' is null or third->>'qr_token'=second->>'qr_token' then raise exception 'Second replacement failed'; end if;
 r:=public.change_class_card(ia,c1,'REPLACE','LOST');
 if r->>'status'<>'EXISTING' or (r->>'card_id')::uuid<>c2 or r->>'card_status'<>'REPLACED' or r->>'qr_token' is not null then raise exception 'Stale replay changed replacement chain'; end if;
 hist:=public.get_class_card_history(ia,oa,null,2);
 if jsonb_array_length(hist->'items')<>2 or (hist->'items'->0->>'card_id')::uuid<>c3 or hist->'items'->0->>'card_status'<>'ACTIVE'
 or (hist->'items'->1->>'card_id')::uuid<>c2 or hist->'items'->1->>'card_status'<>'REPLACED' or not (hist->>'has_more')::boolean or (hist->>'next_before_version')::int<>2 then raise exception 'History first page incorrect'; end if;
 if exists(select 1 from jsonb_array_elements(hist->'items') j where j?'token_digest' or j?'qr_token') then raise exception 'History exposed token'; end if;
 hist:=public.get_class_card_history(ia,oa,2,2);
 if jsonb_array_length(hist->'items')<>1 or (hist->'items'->0->>'card_id')::uuid<>c1 or hist->'items'->0->>'card_status'<>'REPLACED' or (hist->>'has_more')::boolean then raise exception 'History second page incorrect'; end if;
 r:=public.change_class_card(ia,c3,'REVOKE','COMPROMISED');
 if r->>'status'<>'REVOKED' or r->>'card_status'<>'REVOKED' or r->>'qr_token' is not null then raise exception 'Revocation incorrect'; end if;
 r:=public.change_class_card(ia,c3,'REVOKE','COMPROMISED');
 if r->>'status'<>'EXISTING' or r->>'card_status'<>'REVOKED' then raise exception 'Revocation replay incorrect'; end if;
 r:=public.issue_class_card(ia,oa);
 if r->>'status'<>'EXISTING' or r->>'card_status'<>'REVOKED' or (r->>'card_id')::uuid<>c3 or r->>'qr_token' is not null then raise exception 'Revoked entitlement silently reactivated'; end if;
 begin perform public.change_class_card(ia,c3,'REPLACE','LOST'); raise exception 'Revoked card replaced'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_NOT_ACTIVE' then raise; end if; end;
 begin perform public.get_class_card_history(ia,ob); raise exception 'Foreign obligation returned history'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_OBLIGATION_NOT_FOUND' then raise; end if; end;
 begin perform public.get_class_card_history(ib,ob); raise exception 'Foreign institute history allowed'; exception when insufficient_privilege then null; end;
 begin perform 1 from app_private.class_card_tokens; raise exception 'Client read private token table'; exception when insufficient_privilege then null; end;
 p:=public.record_cash_payment(ia,sa2,array[past_o],gen_random_uuid(),2000);
 if p->>'status'<>'CREATED' then raise exception 'Past payment fixture failed'; end if;
 begin perform public.issue_class_card(ia,past_o); raise exception 'Expired period issued new card'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_COVERAGE_INACTIVE' then raise; end if; end;
 perform set_config('lifecycle.c1',c1::text,true); perform set_config('lifecycle.c2',c2::text,true); perform set_config('lifecycle.c3',c3::text,true);
 perform set_config('lifecycle.digest1',encode(sha256(convert_to(original->>'qr_token','UTF8')),'hex'),true);
 perform set_config('lifecycle.digest2',encode(sha256(convert_to(second->>'qr_token','UTF8')),'hex'),true);
 perform set_config('lifecycle.digest3',encode(sha256(convert_to(third->>'qr_token','UTF8')),'hex'),true);
 perform set_config('request.jwt.claim.sub',current_setting('lifecycle.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('lifecycle.staff'),'role','authenticated','session_id',current_setting('lifecycle.ss'),'is_anonymous',false)::text,true);
 r:=public.issue_class_card(ia,oa2);
 if r->>'status'<>'CREATED' or r->>'card_status'<>'ACTIVE' then raise exception 'Delegated issue denied'; end if;
 perform set_config('lifecycle.staff_card',r->>'card_id',true);
 perform set_config('request.jwt.claim.sub',current_setting('lifecycle.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('lifecycle.restricted'),'role','authenticated','session_id',current_setting('lifecycle.rs'),'is_anonymous',false)::text,true);
 begin perform public.change_class_card(ia,(r->>'card_id')::uuid,'REVOKE','LOST'); raise exception 'Restricted staff revoked card'; exception when insufficient_privilege then null; end;
 begin perform public.get_class_card_history(ia,oa); raise exception 'Restricted staff read history'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('lifecycle.ownerb'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('lifecycle.ownerb'),'role','authenticated','session_id',current_setting('lifecycle.bs'),'is_anonymous',false)::text,true);
 begin perform public.change_class_card(ib,c1,'REPLACE','LOST'); raise exception 'Foreign card exposed'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_NOT_FOUND' then raise; end if; end;
end $$;
reset role;
-- Trusted historical fixture simulates a formerly issued card in an expired period.
do $$
declare cid uuid; ia uuid:=current_setting('lifecycle.ia')::uuid; ma uuid:=current_setting('lifecycle.ma')::uuid;
begin
 insert into app_private.class_card_tokens(institute_id,obligation_id,token_digest,issued_by_membership_id)
 values(ia,current_setting('lifecycle.past_o')::uuid,app_private.class_card_token_digest(app_private.generate_class_card_token()),ma) returning id into cid;
 perform set_config('lifecycle.expired_card',cid::text,true);
 if not exists(select 1 from app_private.class_card_tokens where id=current_setting('lifecycle.c1')::uuid and lifecycle_status='REPLACED' and token_digest=decode(current_setting('lifecycle.digest1'),'hex')) or
 not exists(select 1 from app_private.class_card_tokens where id=current_setting('lifecycle.c2')::uuid and lifecycle_status='REPLACED' and token_digest=decode(current_setting('lifecycle.digest2'),'hex')) or
 not exists(select 1 from app_private.class_card_tokens where id=current_setting('lifecycle.c3')::uuid and lifecycle_status='REVOKED' and token_digest=decode(current_setting('lifecycle.digest3'),'hex')) then raise exception 'Historical token digests or states lost'; end if;
 begin update app_private.class_card_tokens set lifecycle_status='ACTIVE',closed_at=null,closed_by_membership_id=null,close_reason=null where id=current_setting('lifecycle.c1')::uuid; raise exception 'Terminal card restored'; exception when object_not_in_prerequisite_state then null; end;
 begin delete from app_private.class_card_tokens where id=current_setting('lifecycle.c1')::uuid; raise exception 'Historical card deleted'; exception when object_not_in_prerequisite_state then null; end;
 begin
 update app_private.class_card_tokens set lifecycle_status='REPLACED',closed_at=clock_timestamp(),closed_by_membership_id=ma,close_reason='LOST' where id=current_setting('lifecycle.staff_card')::uuid;
 set constraints all immediate;
 raise exception 'Replacement without successor committed';
 exception when check_violation then null; end;
 set constraints all deferred;
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('lifecycle.ia')::uuid; past_o uuid:=current_setting('lifecycle.past_o')::uuid; c uuid:=current_setting('lifecycle.expired_card')::uuid; r jsonb; d text;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 r:=public.get_class_card_history(ia,past_o);
 if jsonb_array_length(r->'items')<>1 or r->'items'->0->>'card_status'<>'EXPIRED' or (r->'items'->0->>'card_id')::uuid<>c then raise exception 'Derived expired state wrong'; end if;
 begin perform public.change_class_card(ia,c,'REPLACE','LOST'); raise exception 'Expired card replaced'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'CARD_NOT_ACTIVE' then raise; end if; end;
end $$;
reset role;
delete from public.membership_permissions where membership_id=current_setting('lifecycle.ms')::uuid and permission_code='PAYMENT_RECORD';
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub',current_setting('lifecycle.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('lifecycle.staff'),'role','authenticated','session_id',current_setting('lifecycle.ss'),'is_anonymous',false)::text,true);
 begin perform public.change_class_card(current_setting('lifecycle.ia')::uuid,current_setting('lifecycle.staff_card')::uuid,'REVOKE','LOST'); raise exception 'Revoked permission accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
set constraints all immediate;
do $$ begin
 if (select count(*) from app_private.class_card_tokens)<>5 or (select count(*) from public.payment_transactions)<>2 or (select count(*) from public.payment_allocations)<>3 or (select sum(amount) from public.payment_transactions)<>5200 or (select count(*) from public.audit_events where action='ISSUE_CLASS_CARD')<>2 or (select count(*) from public.audit_events where action='REPLACE_CLASS_CARD')<>2 or (select count(*) from public.audit_events where action='REVOKE_CLASS_CARD')<>1 then raise exception 'Lifecycle changed payment or duplicated card/audit'; end if;
 if exists(select 1 from public.audit_events where action in ('ISSUE_CLASS_CARD','REPLACE_CLASS_CARD','REVOKE_CLASS_CARD') and (coalesce(before_data::text,'')||coalesce(after_data::text,'')) ~ '(token_digest|qr_token)') then raise exception 'Card audit exposed token fields'; end if;
 if has_function_privilege('anon','public.issue_class_card(uuid,uuid)','EXECUTE') or has_function_privilege('anon','public.change_class_card(uuid,uuid,text,text)','EXECUTE') or has_function_privilege('anon','public.get_class_card_history(uuid,uuid,integer,integer)','EXECUTE') or has_function_privilege('authenticated','app_private.generate_class_card_token()','EXECUTE') or has_table_privilege('authenticated','app_private.class_card_tokens','SELECT') or has_table_privilege('authenticated','app_private.class_card_tokens','UPDATE') then raise exception 'Unexpected lifecycle privileges'; end if;
end $$;
select 'CARD-02.3 lifecycle assertions completed' as test_result;
rollback;
