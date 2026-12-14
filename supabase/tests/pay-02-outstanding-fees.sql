-- PAY-02.4 rollback-only read model regression, no hosted fixtures.
begin;
do $$
declare a uuid:='00000000-0000-0000-0000-000000000001'; staff uuid:=gen_random_uuid(); ss uuid:=gen_random_uuid(); other uuid:=gen_random_uuid(); os uuid:=gen_random_uuid(); ia uuid; ib uuid; ma uuid; mb uuid; ms uuid; c uuid; cz uuid; cb uuid; st uuid; st2 uuid; stb uuid; f uuid; fz uuid; fb uuid; pol uuid; m date; prev date; nxt date; today date; p date; due date; days date[]; i integer; person uuid; cl uuid; fee uuid; inst uuid; actor uuid; policy uuid; source text; percent integer; rate integer; amt numeric; code text;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 today:=(now() at time zone 'Asia/Colombo')::date; m:=date_trunc('month',today::timestamp)::date; prev:=(m-interval '1 month')::date; nxt:=(m+interval '1 month')::date;
 insert into auth.users(id,email,email_confirmed_at) values(staff,'pay-query-staff@example.invalid',now()),(other,'pay-query-other@example.invalid',now());
 insert into auth.sessions(id,user_id) values(ss,staff),(os,other);
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('PAY-'||gen_random_uuid(),'Query A','Synthetic','a@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('PAY-'||gen_random_uuid(),'Query B','Synthetic','b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,a,'OWNER_ADMIN','ACTIVE',now()) returning id into ma;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ib,other,'OWNER_ADMIN','ACTIVE',now()) returning id into mb;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,staff,'ADMIN_STAFF','ACTIVE',now()) returning id into ms;
 insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,ms,'PAYMENT_RECORD',ma);
 insert into public.classes(institute_id,class_code,name,subject) values(ia,'QUERY-A','Normal class','Math') returning id into c;
 insert into public.classes(institute_id,class_code,name,subject) values(ia,'QUERY-Z','Zero class','Math') returning id into cz;
 insert into public.classes(institute_id,class_code,name,subject) values(ib,'QUERY-B','Foreign class','Math') returning id into cb;
 insert into public.students(institute_id,student_code,full_name) values(ia,'QUERY-1','Student One') returning id into st;
 insert into public.students(institute_id,student_code,full_name) values(ia,'QUERY-2','Student Two') returning id into st2;
 insert into public.students(institute_id,student_code,full_name) values(ib,'QUERY-B','Foreign Student') returning id into stb;
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,created_by_membership_id)
 values(ia,c,2000,'MONTHLY',jsonb_build_object('day',extract(day from today)::int),prev,ma) returning id into f;
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,created_by_membership_id)
 values(ia,cz,2000,'MONTHLY','{"day":31}',prev,ma) returning id into fz;
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,created_by_membership_id)
 values(ib,cb,9000,'MONTHLY','{"day":31}',prev,mb) returning id into fb;
 insert into public.monthly_fee_policies(institute_id,class_id,effective_from,mode,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,created_by_membership_id)
 values(ia,cz,prev,'CUSTOM',true,50,0,ma) returning id into pol;
 -- Trusted synthetic snapshots for the query layer only, including a second tenant.
 for i in 1..6 loop
   p:=case when i=1 then prev when i=5 then nxt else m end;
   inst:=case when i=6 then ib else ia end; actor:=case when i=6 then mb else ma end;
   cl:=case when i=4 then cz when i=6 then cb else c end;
   person:=case when i=3 then st2 when i=6 then stb else st end;
   fee:=case when i=4 then fz when i=6 then fb else f end;
   policy:=case when i=4 then pol else null end; source:=case when i=4 then 'CLASS' else 'SYSTEM_DEFAULT' end;
   percent:=case when i=4 then 0 else 60 end;
   rate:=case when i=4 then 0 when i=3 then 60 else 100 end;
   amt:=case when i=6 then 9000 when i=4 then 0 when i=3 then 1200 else 2000 end;
   due:=p+least(case when i in (4,6) then 30 else extract(day from today)::int-1 end,(p+interval '1 month')::date-p-1);
   days:=array[p,p+7];
   insert into public.fee_obligations(institute_id,class_id,student_id,period_start,period_end,fee_setting_id,policy_id,policy_source,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,scheduled_dates,eligible_dates,scheduled_days,eligible_days,rate_percent,base_amount,amount,due_date,created_by_membership_id)
   values(inst,cl,person,p,(p+interval '1 month')::date,fee,policy,source,true,50,percent,days,case when i in (3,4) then array[p] else days end,2,case when i in (3,4) then 1 else 2 end,rate,case when i=6 then 9000 else 2000 end,amt,due,actor);
 end loop;
 perform set_config('fq.ia',ia::text,true); perform set_config('fq.ib',ib::text,true); perform set_config('fq.st',st::text,true); perform set_config('fq.stb',stb::text,true); perform set_config('fq.c',c::text,true); perform set_config('fq.cb',cb::text,true);
 perform set_config('fq.prev',prev::text,true); perform set_config('fq.end',((nxt+interval '1 month')::date)::text,true); perform set_config('fq.today',today::text,true);
 perform set_config('fq.staff',staff::text,true); perform set_config('fq.ss',ss::text,true); perform set_config('fq.ms',ms::text,true); perform set_config('fq.other',other::text,true); perform set_config('fq.os',os::text,true);
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('fq.ia')::uuid; ib uuid:=current_setting('fq.ib')::uuid; st uuid:=current_setting('fq.st')::uuid; c uuid:=current_setting('fq.c')::uuid; lo text:=current_setting('fq.prev'); hi text:=current_setting('fq.end'); res jsonb; cur jsonb; first_id text; seen uuid[]:=array[]::uuid[]; j jsonb; n integer:=0;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 res:=public.list_fee_obligations(ia,lo,hi,null,null,'ALL',null,null,2);
 if res->>'balance_basis'<>'GENERATED_OBLIGATIONS_ONLY' or res->>'payments_supported'<>'false' or res->>'as_of_date'<>current_setting('fq.today') or (res->'summary'->>'obligation_count')::int<>5 or (res->'summary'->>'outstanding_total')::numeric<>7200 or (res->'summary'->>'overdue_total')::numeric<>2000 or (res->'summary'->>'due_today_total')::numeric<>3200 or (res->'summary'->>'upcoming_total')::numeric<>2000 or (res->'summary'->>'zero_fee_count')::int<>1 then raise exception 'Incorrect fee summary %',res; end if;
 loop
   n:=n+1; if n>4 then raise exception 'Cursor did not terminate'; end if;
   if (res->'summary'->>'obligation_count')::int<>5 then raise exception 'Summary changed across pages'; end if;
   for j in select value from jsonb_array_elements(res->'items') loop
     if (j->>'id')::uuid=any(seen) then raise exception 'Duplicate cursor row'; end if;
     seen:=array_append(seen,(j->>'id')::uuid);
     if j?'phone' or j?'email' then raise exception 'Contact data leaked'; end if;
   end loop;
   exit when not (res->>'has_more')::boolean;
   cur:=res->'next_cursor';
   res:=public.list_fee_obligations(ia,lo,hi,null,null,'ALL',(cur->>'after_due_date')::date,(cur->>'after_id')::uuid,2);
 end loop;
 if cardinality(seen)<>5 or res->'next_cursor'<>'null'::jsonb then raise exception 'Incorrect pagination'; end if;
 res:=public.list_fee_obligations(ia,lo,hi,st,c,'OUTSTANDING');
 if (res->'summary'->>'obligation_count')::int<>3 or (res->'summary'->>'outstanding_total')::numeric<>6000 then raise exception 'Student/class filter wrong'; end if;
 res:=public.list_fee_obligations(ia,lo,hi,null,null,'OVERDUE');
 if (res->'summary'->>'obligation_count')::int<>1 then raise exception 'Overdue filter wrong'; end if;
 res:=public.list_fee_obligations(ia,lo,hi,null,null,'DUE_TODAY');
 if (res->'summary'->>'obligation_count')::int<>2 then raise exception 'Due today filter wrong'; end if;
 res:=public.list_fee_obligations(ia,lo,hi,null,null,'UPCOMING');
 if (res->'summary'->>'obligation_count')::int<>1 then raise exception 'Upcoming filter wrong'; end if;
 res:=public.list_fee_obligations(ia,lo,hi,null,null,'ZERO_FEE');
 if (res->'summary'->>'obligation_count')::int<>1 or (res->'summary'->>'outstanding_total')::numeric<>0 then raise exception 'Zero fee filter wrong'; end if;
 res:=public.list_fee_obligations(ia,'2000-01-01','2000-02-01');
 if res->'items'<>'[]'::jsonb or (res->'summary'->>'outstanding_total')::numeric<>0 then raise exception 'Empty range wrong'; end if;
 begin perform public.list_fee_obligations(ia,lo,hi,null,null,'BAD'); raise exception 'Invalid filter allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.list_fee_obligations(ia,lo,hi,null,null,'ALL',null,null,101); raise exception 'Invalid size allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.list_fee_obligations(ia,lo,hi,null,null,'ALL',lo::date,null); raise exception 'Partial cursor allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.list_fee_obligations(ia,'2000-01-01','2001-02-01'); raise exception 'Oversized range allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.list_fee_obligations(ia,lo,hi,current_setting('fq.stb')::uuid); raise exception 'Foreign student allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.list_fee_obligations(ia,lo,hi,null,current_setting('fq.cb')::uuid); raise exception 'Foreign class allowed'; exception when invalid_parameter_value then null; end;
 begin perform public.list_fee_obligations(ib,lo,hi); raise exception 'Foreign tenant allowed'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('fq.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('fq.staff'),'role','authenticated','session_id',current_setting('fq.ss'),'is_anonymous',false)::text,true);
 if (public.list_fee_obligations(ia,lo,hi)->'summary'->>'outstanding_total')::numeric<>7200 then raise exception 'Staff read failed'; end if;
 perform set_config('request.jwt.claim.sub',current_setting('fq.other'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('fq.other'),'role','authenticated','session_id',current_setting('fq.os'),'is_anonymous',false)::text,true);
 if (public.list_fee_obligations(ib,lo,hi)->'summary'->>'outstanding_total')::numeric<>9000 then raise exception 'Foreign tenant own read failed'; end if;
end $$;
reset role;
delete from public.membership_permissions where membership_id=current_setting('fq.ms')::uuid and permission_code='PAYMENT_RECORD';
set local role authenticated;
do $$ begin
 perform set_config('request.jwt.claim.sub',current_setting('fq.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('fq.staff'),'role','authenticated','session_id',current_setting('fq.ss'),'is_anonymous',false)::text,true);
 begin perform public.list_fee_obligations(current_setting('fq.ia')::uuid,current_setting('fq.prev'),current_setting('fq.end')); raise exception 'Revoked staff allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if has_function_privilege('anon','public.list_fee_obligations(uuid,text,text,uuid,uuid,text,date,uuid,integer)','EXECUTE') or has_function_privilege('anon','app_private.list_fee_obligations(uuid,text,text,uuid,uuid,text,date,uuid,integer)','EXECUTE') or (select prosecdef from pg_proc where oid='public.list_fee_obligations(uuid,text,text,uuid,uuid,text,date,uuid,integer)'::regprocedure) then raise exception 'Unexpected query grants'; end if;
end $$;
select 'PAY-02.4 outstanding fee assertions completed' as test_result;
rollback;
