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
declare ia uuid:=current_setting('gen.ia')::uuid; c uuid:=current_setting('gen.c')::uuid; c2 uuid:=current_setting('gen.c2')::uuid; c3 uuid:=current_setting('gen.c3')::uuid; st uuid:=current_setting('gen.st')::uuid; st4 uuid:=current_setting('gen.st4')::uuid; m text:=current_setting('gen.m'); q jsonb; res jsonb; again jsonb; k uuid:=gen_random_uuid(); d text; x jsonb;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 q:=public.monthly_fee_preview(ia,c2,st,m);
 if (q->>'base_amount')::numeric<>2000 then raise exception 'First class date fee not selected'; end if;
 q:=public.monthly_fee_preview(ia,c3,st4,m);
 if (q->>'due_date')::date<>m::date+8 then raise exception 'Late due date wrong'; end if;
 q:=public.preview_monthly_fee_batch(ia,array[c,c2,c3],m);
 if (q->>'ready_count')::int<>4 or (q->>'blocked_count')::int<>0 or (q->>'new_total')::numeric<>7000 then raise exception 'Batch quote incorrect %',q; end if;
 begin perform public.generate_monthly_fee_batch(ia,array[c,c2,c3],m,k,q,false); raise exception 'No confirmation allowed'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'BATCH_CONFIRMATION_REQUIRED' then raise; end if; end;
 begin perform public.generate_monthly_fee_batch(ia,array[c,c2,c3],m,k,q||jsonb_build_object('new_total',1),true); raise exception 'Tampered preview allowed'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'BATCH_PREVIEW_CHANGED' then raise; end if; end;
 res:=public.generate_monthly_fee_batch(ia,array[c,c2,c3],m,k,q,true);
 if (res->>'created_count')::int<>4 then raise exception 'Batch issue incorrect %',res; end if;
 again:=public.generate_monthly_fee_batch(ia,array[c,c2,c3],m,k,q,true);
 if again is distinct from res then raise exception 'Batch replay changed'; end if;
 begin perform public.generate_monthly_fee_batch(ia,array[c,c2,c3],m,k,q||jsonb_build_object('new_total',1),true); raise exception 'Changed replay accepted'; exception when invalid_parameter_value then get stacked diagnostics d=pg_exception_detail; if d is distinct from 'BATCH_REQUEST_CONFLICT' then raise; end if; end;
 x:=public.preview_monthly_fee_batch(ia,array[c,c2,c3],m);
 if (x->>'ready_count')::int<>0 or (x->>'existing_count')::int<>4 then raise exception 'New preview should retain existing'; end if;
 res:=public.generate_monthly_fee_batch(ia,array[c,c2,c3],m,gen_random_uuid(),x,true);
 if (res->>'created_count')::int<>0 or (res->>'existing_count')::int<>4 then raise exception 'Existing batch duplicated'; end if;
 begin perform public.preview_monthly_fee_batch(ia,array[c,c],m); raise exception 'Duplicate class allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.preview_monthly_fee_batch(ia,array[current_setting('gen.fc')::uuid],m); raise exception 'Foreign class allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.preview_monthly_fee_batch(current_setting('gen.ib')::uuid,array[c],m); raise exception 'Foreign tenant allowed'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('gen.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('gen.staff'),'role','authenticated','session_id',current_setting('gen.ss'),'is_anonymous',false)::text,true);
 begin perform public.preview_monthly_fee_batch(ia,array[c],m); raise exception 'Staff preview allowed'; exception when insufficient_privilege then null; end;
 begin perform public.generate_monthly_fee_batch(ia,array[c,c2,c3],m,k,q,true); raise exception 'Staff replay allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if (select count(*) from public.fee_obligations where institute_id=current_setting('gen.ia')::uuid)<>4 or (select count(*) from public.audit_events where institute_id=current_setting('gen.ia')::uuid and action='GENERATE_MONTHLY_FEE_OBLIGATION')<>4 then raise exception 'Obligation/audit mismatch'; end if;
 if exists(select 1 from public.payment_transactions where institute_id=current_setting('gen.ia')::uuid) or exists(select 1 from app_private.class_card_tokens where institute_id=current_setting('gen.ia')::uuid) then raise exception 'Batch created payment/card'; end if;
 if has_table_privilege('authenticated','app_private.monthly_fee_batch_requests','SELECT') or has_function_privilege('anon','public.generate_monthly_fee_batch(uuid,uuid[],text,uuid,jsonb,boolean)','EXECUTE') then raise exception 'Batch privileges exposed'; end if;
end $$;
select 'PAY-06 monthly billing and batch regression passed' as test_result;
rollback;
