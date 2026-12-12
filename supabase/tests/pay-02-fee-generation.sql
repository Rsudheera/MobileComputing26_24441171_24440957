-- PAY-02.3 rollback-only generation regression.
begin;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; staff uuid:=gen_random_uuid(); ss uuid:=gen_random_uuid(); ia uuid; ib uuid; ma uuid; ms uuid; c uuid; c2 uuid; c3 uuid; c4 uuid; fc uuid; st uuid; st2 uuid; st3 uuid; st4 uuid; m date; d date; cl uuid;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 m:=date_trunc('month',now() at time zone 'Asia/Colombo')::date;
 insert into auth.users(id,email,email_confirmed_at) values(staff,'pay-generation@example.invalid',now());
 insert into auth.sessions(id,user_id) values(ss,staff);
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('PAY-'||gen_random_uuid(),'Synthetic fee A','Synthetic','a@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('PAY-'||gen_random_uuid(),'Synthetic fee B','Synthetic','b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,a,'OWNER_ADMIN','ACTIVE',now()) returning id into ma;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,staff,'ADMIN_STAFF','ACTIVE',now()) returning id into ms;
 insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,ms,'PAYMENT_RECORD',ma);
 insert into public.classes(institute_id,class_code,name,subject) values(ia,'GEN-1','Synthetic class','Math') returning id into c;
 insert into public.classes(institute_id,class_code,name,subject) values(ia,'GEN-2','Mixed fees','Math') returning id into c2;
 insert into public.classes(institute_id,class_code,name,subject) values(ia,'GEN-3','Early due date','Math') returning id into c3;
 insert into public.classes(institute_id,class_code,name,subject) values(ia,'GEN-4','No sessions','Math') returning id into c4;
 insert into public.classes(institute_id,class_code,name,subject) values(ib,'GEN-1','Foreign class','Math') returning id into fc;
 insert into public.students(institute_id,student_code,full_name) values(ia,'GEN-1','Half coverage') returning id into st;
 insert into public.students(institute_id,student_code,full_name) values(ia,'GEN-2','Full coverage') returning id into st2;
 insert into public.students(institute_id,student_code,full_name) values(ia,'GEN-3','No coverage') returning id into st3;
 insert into public.students(institute_id,student_code,full_name) values(ia,'GEN-4','Late join') returning id into st4;
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,effective_to,created_by_membership_id)
 values(ia,c,2000,'MONTHLY','{"day":31}',m,null,ma),(ia,c2,2000,'MONTHLY','{"day":31}',m,m+10,ma),(ia,c2,3000,'MONTHLY','{"day":31}',m+10,null,ma),(ia,c3,2000,'MONTHLY','{"day":1}',m,null,ma);
 insert into public.monthly_fee_policies(institute_id,effective_from,mode,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,created_by_membership_id)
 values(ia,m,'CUSTOM',true,50,75,ma);
 foreach cl in array array[c,c2,c3] loop
 foreach d in array array[m+1,m+8,m+15,m+22] loop
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ia,cl,d,(d+time '09:00') at time zone 'Asia/Colombo',(d+time '10:00') at time zone 'Asia/Colombo','Synthetic');
 end loop;
 end loop;
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,status,created_by_membership_id)
 values(ia,st,c,m,m+10,'WITHDRAWN',ma),(ia,st2,c,m,null,'ACTIVE',ma),(ia,st3,c,m+1,m+1,'WITHDRAWN',ma),
 (ia,st,c2,m,m+10,'WITHDRAWN',ma),(ia,st4,c3,m+8,null,'ACTIVE',ma);
 perform set_config('gen.ia',ia::text,true); perform set_config('gen.ib',ib::text,true); perform set_config('gen.c',c::text,true); perform set_config('gen.c2',c2::text,true); perform set_config('gen.c3',c3::text,true); perform set_config('gen.c4',c4::text,true); perform set_config('gen.fc',fc::text,true);
 perform set_config('gen.st',st::text,true); perform set_config('gen.st2',st2::text,true); perform set_config('gen.st3',st3::text,true); perform set_config('gen.st4',st4::text,true); perform set_config('gen.m',m::text,true); perform set_config('gen.staff',staff::text,true); perform set_config('gen.ss',ss::text,true);
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('gen.ia')::uuid; c uuid:=current_setting('gen.c')::uuid; st uuid:=current_setting('gen.st')::uuid; st2 uuid:=current_setting('gen.st2')::uuid; st3 uuid:=current_setting('gen.st3')::uuid; m text:=current_setting('gen.m'); q jsonb; res jsonb; first_id text; c2 uuid:=current_setting('gen.c2')::uuid; c3 uuid:=current_setting('gen.c3')::uuid; c4 uuid:=current_setting('gen.c4')::uuid; st4 uuid:=current_setting('gen.st4')::uuid;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 q:=public.monthly_fee_preview(ia,c,st,m);
 begin perform public.generate_monthly_fee_obligation(ia,c,st,m,q,false); raise exception 'Unconfirmed schedule accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.generate_monthly_fee_obligation(ia,c,st,m,q||jsonb_build_object('amount',1),true); raise exception 'Tampered quote accepted'; exception when invalid_parameter_value then null; end;
 res:=public.generate_monthly_fee_obligation(ia,c,st,m,q,true);
 if res->>'status'<>'CREATED' or (res->'obligation'->>'amount')::numeric<>1500 or (res->'obligation'->>'eligible_days')::integer<>2 or res->'obligation'->>'policy_source'<>'INSTITUTE' then raise exception 'Reduced fee generation incorrect %',res; end if;
 first_id:=res->'obligation'->>'id';
 res:=public.generate_monthly_fee_obligation(ia,c,st,m,null,false);
 if res->>'status'<>'EXISTING' or res->'obligation'->>'id'<>first_id then raise exception 'Replay incorrect %',res; end if;
 q:=public.monthly_fee_preview(ia,c,st2,m);
 res:=public.generate_monthly_fee_obligation(ia,c,st2,m,q,true);
 if res->>'status'<>'CREATED' or (res->'obligation'->>'amount')::numeric<>2000 then raise exception 'Full fee incorrect %',res; end if;
 q:=public.monthly_fee_preview(ia,c,st3,m);
 res:=public.generate_monthly_fee_obligation(ia,c,st3,m,q,true);
 if res->>'status'<>'NO_ELIGIBLE_DAYS' or res->'obligation'<>'null'::jsonb then raise exception 'Zero coverage generated obligation %',res; end if;
 q:=public.monthly_fee_preview(ia,c4,st,m);
 begin perform public.generate_monthly_fee_obligation(ia,c4,st,m,q,true); raise exception 'No schedule accepted'; exception when invalid_parameter_value then null; end;
 q:=public.monthly_fee_preview(ia,c2,st,m);
 begin perform public.generate_monthly_fee_obligation(ia,c2,st,m,q,true); raise exception 'Mixed versions accepted'; exception when invalid_parameter_value then null; end;
 q:=public.monthly_fee_preview(ia,c3,st4,m);
 begin perform public.generate_monthly_fee_obligation(ia,c3,st4,m,q,true); raise exception 'Late join ambiguous due date accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.generate_monthly_fee_obligation(ia,c,st,((m::date+interval '1 month')::date)::text,'{}',true); raise exception 'Future generation accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.generate_monthly_fee_obligation(ia,current_setting('gen.fc')::uuid,st,m,'{}',true); raise exception 'Foreign class accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.generate_monthly_fee_obligation(current_setting('gen.ib')::uuid,c,st,m,'{}',true); raise exception 'Foreign tenant accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('gen.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('gen.staff'),'role','authenticated','session_id',current_setting('gen.ss'),'is_anonymous',false)::text,true);
 begin perform public.generate_monthly_fee_obligation(ia,c,st,m,'{}',true); raise exception 'Staff generated or replayed'; exception when insufficient_privilege then null; end;
 if (select count(*) from public.fee_obligations where institute_id=ia)<>2 then raise exception 'Staff read or obligation count incorrect'; end if;
end $$;
reset role;
do $$ begin
 if (select count(*) from public.fee_obligations where institute_id=current_setting('gen.ia')::uuid)<>2 or (select count(*) from public.audit_events where institute_id=current_setting('gen.ia')::uuid and action='GENERATE_MONTHLY_FEE_OBLIGATION')<>2 then raise exception 'Obligation/audit count mismatch'; end if;
 if has_function_privilege('anon','public.generate_monthly_fee_obligation(uuid,uuid,uuid,text,jsonb,boolean)','EXECUTE') or has_function_privilege('anon','app_private.generate_monthly_fee_obligation(uuid,uuid,uuid,text,jsonb,boolean)','EXECUTE') or (select prosecdef from pg_proc where oid='public.generate_monthly_fee_obligation(uuid,uuid,uuid,text,jsonb,boolean)'::regprocedure) then raise exception 'Unexpected generation grants'; end if;
end $$;
select 'PAY-02.3 fee generation assertions completed' as test_result;
rollback;
