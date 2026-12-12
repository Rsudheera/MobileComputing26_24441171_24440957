-- PAY-02.1 rollback-only monthly fee preview regression.
begin;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; staff uuid:=gen_random_uuid(); staff_session uuid:=gen_random_uuid();
 ia uuid; ib uuid; ma uuid; ms uuid; c uuid; foreign_c uuid; st uuid; st2 uuid; st3 uuid; d date; f uuid; pc uuid; m date;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 if app_private.monthly_fee_rate(8,5,true,50,60)<>100 or app_private.monthly_fee_rate(8,4,true,50,60)<>60 or app_private.monthly_fee_rate(8,3,true,50,60)<>60 or app_private.monthly_fee_rate(8,0,true,50,60)<>0 or app_private.monthly_fee_rate(0,0,true,50,60)<>0 or app_private.monthly_fee_rate(3,2,true,50,60)<>100 then raise exception 'Rate threshold incorrect'; end if;
 if app_private.monthly_fee_rate(8,4,true,40,75)<>100 or app_private.monthly_fee_rate(8,4,true,70,75)<>75 or app_private.monthly_fee_rate(8,1,false,50,60)<>100 or app_private.monthly_fee_rate(8,0,false,50,60)<>0 then raise exception 'Configurable rate incorrect'; end if;
 begin perform app_private.monthly_fee_rate(4,5,true,50,60); raise exception 'Invalid counts accepted'; exception when invalid_parameter_value then null; end;
 begin perform app_private.monthly_fee_rate(null,0,true,50,60); raise exception 'Null counts accepted'; exception when invalid_parameter_value then null; end;
 insert into auth.users(id,email,email_confirmed_at) values(staff,'pay-staff@example.invalid',now());
 insert into auth.sessions(id,user_id) values(staff_session,staff);
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('PAY-'||gen_random_uuid(),'Synthetic fee A','Synthetic','a@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('PAY-'||gen_random_uuid(),'Synthetic fee B','Synthetic','b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,a,'OWNER_ADMIN','ACTIVE',now()) returning id into ma;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,staff,'ADMIN_STAFF','ACTIVE',now()) returning id into ms;
 insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,ms,'PAYMENT_RECORD',ma);
 insert into public.classes(institute_id,class_code,name,subject) values(ia,'PAY-1','Synthetic class','Math') returning id into c;
 insert into public.classes(institute_id,class_code,name,subject) values(ib,'PAY-1','Foreign class','Math') returning id into foreign_c;
 insert into public.students(institute_id,student_code,full_name) values(ia,'PAY-1','Half coverage') returning id into st;
 insert into public.students(institute_id,student_code,full_name) values(ia,'PAY-2','Full coverage') returning id into st2;
 insert into public.students(institute_id,student_code,full_name) values(ia,'PAY-3','No coverage') returning id into st3;
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,effective_to,created_by_membership_id)
 values(ia,c,2000.01,'MONTHLY','{"day":31}',date '2028-02-01',date '2028-02-20',ma) returning id into f;
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,created_by_membership_id)
 values(ia,c,3000,'MONTHLY','{"day":15}',date '2028-02-20',ma);
 foreach d in array array[date '2028-02-02',date '2028-02-09',date '2028-02-16',date '2028-02-23'] loop
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ia,c,d,(d+time '09:00') at time zone 'Asia/Colombo',(d+time '10:00') at time zone 'Asia/Colombo','Synthetic');
 end loop;
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name,status)
 values(ia,c,date '2028-02-02',timestamptz '2028-02-02 11:00+05:30',timestamptz '2028-02-02 12:00+05:30','Synthetic','COMPLETED'),
 (ia,c,date '2028-02-05',timestamptz '2028-02-05 11:00+05:30',timestamptz '2028-02-05 12:00+05:30','Synthetic','CANCELLED');
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,status,created_by_membership_id)
 values(ia,st,c,date '2028-02-01',date '2028-02-10','WITHDRAWN',ma),
 (ia,st2,c,date '2028-02-09',null,'ACTIVE',ma),
 (ia,st3,c,date '2028-02-16',date '2028-02-16','WITHDRAWN',ma);
 -- A separate future month fixture exercises the public policy APIs without relying on a fixed current date.
 m:=(date_trunc('month',now() at time zone 'Asia/Colombo')+interval '1 month')::date;
 insert into public.classes(institute_id,class_code,name,subject) values(ia,'PAY-POLICY','Policy class','Math') returning id into pc;
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,created_by_membership_id)
 values(ia,pc,2000,'MONTHLY','{"day":15}',m,ma);
 foreach d in array array[m+1,m+8,m+15,m+22] loop
   insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
   values(ia,pc,d,(d+time '13:00') at time zone 'Asia/Colombo',(d+time '14:00') at time zone 'Asia/Colombo','Policy venue');
 end loop;
 insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,status,created_by_membership_id)
 values(ia,st,pc,m,m+10,'ACTIVE',ma);
 perform set_config('pay.pc',pc::text,true); perform set_config('pay.month',m::text,true);
 perform set_config('pay.ia',ia::text,true); perform set_config('pay.ib',ib::text,true);
 perform set_config('pay.c',c::text,true); perform set_config('pay.foreign_c',foreign_c::text,true);
 perform set_config('pay.st',st::text,true); perform set_config('pay.st2',st2::text,true); perform set_config('pay.st3',st3::text,true);
 perform set_config('pay.f',f::text,true); perform set_config('pay.staff',staff::text,true); perform set_config('pay.staff_session',staff_session::text,true); perform set_config('pay.ms',ms::text,true);
end $$;
set local role authenticated;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; sa uuid:='00000000-0000-0000-0000-000000000002';
 ia uuid:=current_setting('pay.ia')::uuid; c uuid:=current_setting('pay.c')::uuid; st uuid:=current_setting('pay.st')::uuid; res jsonb; pc uuid:=current_setting('pay.pc')::uuid; m date:=current_setting('pay.month')::date; next_m date; pol jsonb; v_id uuid;
begin
 perform set_config('request.jwt.claim.sub',a::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','session_id',sa,'is_anonymous',false)::text,true);
 res:=public.monthly_fee_preview(ia,c,st,'2028-02-01');
 if res->>'status'<>'PREVIEW' or res->>'binding'<>'false' or (res->>'scheduled_days')::integer<>4 or (res->>'eligible_days')::integer<>2 or (res->>'rate_percent')::integer<>60 or (res->>'amount')::numeric<>1200.01 or res->>'due_date'<>'2028-02-29' or res->>'fee_setting_id'<>current_setting('pay.f') then raise exception 'Half fee preview wrong %',res; end if;
 if public.monthly_fee_preview(ia,c,st,'2028-02-01')<>res then raise exception 'Preview changed on replay'; end if;
 res:=public.monthly_fee_preview(ia,c,current_setting('pay.st2')::uuid,'2028-02-01');
 if (res->>'rate_percent')::integer<>100 or (res->>'amount')::numeric<>2000.01 or (res->>'eligible_days')::integer<>3 then raise exception 'Full fee preview wrong %',res; end if;
 res:=public.monthly_fee_preview(ia,c,current_setting('pay.st3')::uuid,'2028-02-01');
 if res->>'status'<>'NO_ELIGIBLE_DAYS' or (res->>'amount')::numeric<>0 then raise exception 'Zero coverage wrong %',res; end if;
 res:=public.monthly_fee_preview(ia,c,st,'2028-03-01');
 if res->>'status'<>'NO_SCHEDULE' or res->'amount'<>'null'::jsonb then raise exception 'Empty schedule must not be quoted as free'; end if;
 begin perform public.monthly_fee_preview(ia,c,st,'2028-02-02'); raise exception 'Non-month start accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.monthly_fee_preview(ia,current_setting('pay.foreign_c')::uuid,st,'2028-02-01'); raise exception 'Foreign class accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.monthly_fee_preview(current_setting('pay.ib')::uuid,c,st,'2028-02-01'); raise exception 'Foreign tenant accepted'; exception when insufficient_privilege then null; end;
 -- Owner configuration and policy inheritance; date selection is by billing month.
 next_m:=(m+interval '1 month')::date;
 pol:=public.get_monthly_fee_policy(ia,pc,m::text);
 if pol->>'source'<>'SYSTEM_DEFAULT' or (pol->>'eligibility_threshold')::integer<>50 or (pol->>'reduced_fee_percent')::integer<>60 then raise exception 'Default policy wrong %',pol; end if;
 pol:=public.set_monthly_fee_policy(ia,null,m::text,'CUSTOM',true,50,75);
 v_id:=(pol->>'id')::uuid;
 res:=public.monthly_fee_preview(ia,pc,st,m::text);
 if res->'policy'->>'source'<>'INSTITUTE' or res->'policy'->>'policy_id'<>v_id::text or (res->>'rate_percent')::integer<>75 or (res->>'amount')::numeric<>1500 then raise exception 'Institute policy not applied %',res; end if;
 if public.get_monthly_fee_policy(ia,pc,(m-interval '1 month')::date::text)->>'source'<>'SYSTEM_DEFAULT' then raise exception 'Earlier policy changed'; end if;
 pol:=public.set_monthly_fee_policy(ia,pc,m::text,'CUSTOM',true,40,25);
 res:=public.monthly_fee_preview(ia,pc,st,m::text);
 if res->'policy'->>'source'<>'CLASS' or (res->>'rate_percent')::integer<>100 or (res->>'amount')::numeric<>2000 then raise exception 'Class override not applied %',res; end if;
 if public.get_monthly_fee_policy(ia,c,m::text)->>'source'<>'INSTITUTE' then raise exception 'Override leaked to another class'; end if;
 pol:=public.set_monthly_fee_policy(ia,null,next_m::text,'CUSTOM',false,70,80);
 pol:=public.set_monthly_fee_policy(ia,pc,next_m::text,'INHERIT',null,null,null);
 if pol->'policy'->>'source'<>'INSTITUTE' or (pol->'policy'->>'reduced_fee_enabled')::boolean then raise exception 'Class inheritance reset failed %',pol; end if;
 if public.get_monthly_fee_policy(ia,pc,m::text)->>'source'<>'CLASS' then raise exception 'Earlier override overwritten'; end if;
 if (select count(*) from public.monthly_fee_policies where institute_id=ia)<>4 then raise exception 'Policy history missing'; end if;
 begin perform public.set_monthly_fee_policy(ia,null,m::text,'CUSTOM',true,50,80); raise exception 'Duplicate version accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.set_monthly_fee_policy(ia,null,(m-interval '2 months')::date::text,'CUSTOM',true,50,80); raise exception 'Backdated policy accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.set_monthly_fee_policy(ia,null,(next_m+interval '1 month')::date::text,'CUSTOM',true,101,80); raise exception 'Invalid threshold accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.set_monthly_fee_policy(ia,null,(next_m+interval '1 month')::date::text,'CUSTOM',true,50,-1); raise exception 'Invalid rate accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.set_monthly_fee_policy(ia,null,(next_m+interval '1 month')::date::text,'INHERIT',null,null,null); raise exception 'Institute inherit accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.set_monthly_fee_policy(ia,current_setting('pay.foreign_c')::uuid,next_m::text,'CUSTOM',true,50,80); raise exception 'Foreign class policy accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.get_monthly_fee_policy(current_setting('pay.ib')::uuid,null,m::text); raise exception 'Foreign policy read accepted'; exception when insufficient_privilege then null; end;
 begin perform public.set_monthly_fee_policy(current_setting('pay.ib')::uuid,null,m::text,'CUSTOM',true,50,80); raise exception 'Foreign policy write accepted'; exception when insufficient_privilege then null; end;
 begin update public.monthly_fee_policies set reduced_fee_percent=99 where id=v_id; raise exception 'Direct update allowed'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('pay.staff'),true); perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('pay.staff'),'role','authenticated','session_id',current_setting('pay.staff_session'),'is_anonymous',false)::text,true);
 if (public.monthly_fee_preview(ia,pc,st,m::text)->>'rate_percent')::integer<>100 then raise exception 'Delegated payment staff denied'; end if;
 if public.get_monthly_fee_policy(ia,pc,m::text)->>'source'<>'CLASS' then raise exception 'Delegated effective policy read failed'; end if;
 if exists(select 1 from public.monthly_fee_policies) then raise exception 'Staff read raw policy history'; end if;
 begin perform public.set_monthly_fee_policy(ia,pc,(next_m+interval '1 month')::date::text,'CUSTOM',true,50,90); raise exception 'Staff changed policy'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if (select count(*) from public.audit_events where institute_id=current_setting('pay.ia')::uuid and action='SET_MONTHLY_FEE_POLICY')<>4 then raise exception 'Policy audit history missing'; end if;
end $$;
delete from public.membership_permissions where membership_id=current_setting('pay.ms')::uuid and permission_code='PAYMENT_RECORD';
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub',current_setting('pay.staff'),true); perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('pay.staff'),'role','authenticated','session_id',current_setting('pay.staff_session'),'is_anonymous',false)::text,true);
 begin perform public.monthly_fee_preview(current_setting('pay.ia')::uuid,current_setting('pay.c')::uuid,current_setting('pay.st')::uuid,'2028-02-01'); raise exception 'Revoked staff allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if has_table_privilege('authenticated','public.monthly_fee_policies','INSERT') or has_table_privilege('authenticated','public.monthly_fee_policies','UPDATE') or has_table_privilege('authenticated','public.monthly_fee_policies','DELETE') or has_table_privilege('anon','public.monthly_fee_policies','SELECT') or has_function_privilege('anon','public.set_monthly_fee_policy(uuid,uuid,text,text,boolean,integer,integer)','EXECUTE') or has_function_privilege('anon','public.get_monthly_fee_policy(uuid,uuid,text)','EXECUTE') or has_function_privilege('authenticated','app_private.resolve_monthly_fee_policy(uuid,uuid,date)','EXECUTE') or has_function_privilege('anon','public.monthly_fee_preview(uuid,uuid,uuid,text)','EXECUTE') or has_function_privilege('anon','app_private.monthly_fee_preview(uuid,uuid,uuid,text)','EXECUTE') or has_function_privilege('authenticated','app_private.monthly_fee_rate(integer,integer,boolean,integer,integer)','EXECUTE') or (select prosecdef from pg_proc where oid='public.monthly_fee_preview(uuid,uuid,uuid,text)'::regprocedure) then raise exception 'Unexpected fee preview grants'; end if;
end $$;
select 'PAY-02.1 monthly fee preview assertions completed' as test_result;
rollback;
