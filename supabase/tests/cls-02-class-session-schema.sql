-- CLS-02 schema slice, development only, after reviewed migration.
-- Substitute two existing confirmed disposable identities privately. All rows rolled back.
begin;
do $$
declare
 a uuid := '00000000-0000-0000-0000-000000000001';
 b uuid := '00000000-0000-0000-0000-000000000002';
 ia uuid; ib uuid; ma uuid; mb uuid; ca uuid; cb uuid; sa uuid;
begin
 if a=b or (select count(*) from auth.users where id in(a,b) and email_confirmed_at is not null and not coalesce(is_anonymous,false))<>2 then raise exception 'Two confirmed disposable identities required'; end if;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('CLS02-'||gen_random_uuid(),'Synthetic A','Synthetic','a@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('CLS02-'||gen_random_uuid(),'Synthetic B','Synthetic','b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,a,'OWNER_ADMIN','ACTIVE',now()) returning id into ma;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ib,b,'OWNER_ADMIN','ACTIVE',now()) returning id into mb;
 insert into public.classes(institute_id,class_code,name,subject) values(ia,'MATH-01','Synthetic A','Mathematics') returning id into ca;
 insert into public.classes(institute_id,class_code,name,subject) values(ib,'MATH-01','Synthetic B','Mathematics') returning id into cb;
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,effective_to,created_by_membership_id)
 values(ia,ca,2000,'MONTHLY','{"day":10}',date '2027-01-01',date '2027-02-01',ma);
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,created_by_membership_id)
 values(ia,ca,2500,'MONTHLY','{"day":10}',date '2027-02-01',ma);
 begin
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,created_by_membership_id)
 values(ia,ca,3000,'MONTHLY','{}',date '2027-01-15',ma);
 raise exception 'Overlapping fee period accepted';
 exception when exclusion_violation then null; end;
 begin
 insert into public.class_fee_settings(institute_id,class_id,amount,fee_cycle,due_date_rule,effective_from,effective_to,created_by_membership_id)
 values(ia,ca,1000,'MONTHLY','{}',date '2026-12-01',date '2027-01-01',mb);
 raise exception 'Cross-tenant actor accepted';
 exception when foreign_key_violation then null; end;
 insert into public.class_schedule_rules(institute_id,class_id,weekday,start_local_time,end_local_time,venue_name,effective_from)
 values(ia,ca,1,time '16:00',time '18:00','Synthetic venue',date '2027-01-01');
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ia,ca,date '2027-01-04',timestamptz '2027-01-04 10:30+00',timestamptz '2027-01-04 12:30+00','Synthetic venue') returning id into sa;
 begin
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ia,cb,date '2027-01-04',timestamptz '2027-01-04 10:30+00',timestamptz '2027-01-04 12:30+00','Synthetic venue');
 raise exception 'Foreign class accepted'; exception when foreign_key_violation then null; end;
 begin
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ia,ca,date '2027-01-04',timestamptz '2027-01-04 10:30+00',timestamptz '2027-01-04 12:30+00','Synthetic venue');
 raise exception 'Duplicate session accepted'; exception when unique_violation then null; end;
 begin
 insert into public.sessions(institute_id,class_id,session_date,starts_at,ends_at,venue_name)
 values(ib,cb,date '2027-01-04',timestamptz '2027-01-04 12:30+00',timestamptz '2027-01-04 10:30+00','Synthetic venue');
 raise exception 'Invalid time range accepted'; exception when check_violation then null; end;
 perform set_config('cls02.a',a::text,true); perform set_config('cls02.b',b::text,true);
 perform set_config('cls02.ia',ia::text,true); perform set_config('cls02.ib',ib::text,true); perform set_config('cls02.ca',ca::text,true);
end $$;
set local role authenticated;
do $$
declare a uuid:=current_setting('cls02.a')::uuid; b uuid:=current_setting('cls02.b')::uuid; ia uuid:=current_setting('cls02.ia')::uuid; ib uuid:=current_setting('cls02.ib')::uuid;
begin
 perform set_config('request.jwt.claim.sub',a::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','is_anonymous',false)::text,true);
 if (select count(*) from public.classes where institute_id in(ia,ib))<>1 or not exists(select 1 from public.classes where institute_id=ia) then raise exception 'Class owner RLS failed'; end if;
 if (select count(*) from public.class_fee_settings where institute_id=ia)<>2 or (select count(*) from public.class_schedule_rules where institute_id=ia)<>1 or (select count(*) from public.sessions where institute_id=ia)<>1 then raise exception 'Related read failed'; end if;
 begin update public.classes set name='Unauthorized' where institute_id=ia; raise exception 'Direct update allowed'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',b::text,true); perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','is_anonymous',false)::text,true);
 if exists(select 1 from public.classes where institute_id=ia) or exists(select 1 from public.sessions where institute_id=ia) or exists(select 1 from public.class_fee_settings where institute_id=ia) or exists(select 1 from public.class_schedule_rules where institute_id=ia) then raise exception 'Cross-tenant read allowed'; end if;
end $$;
reset role;
set local role anon;
do $$ begin
 begin perform id from public.classes; raise exception 'Anonymous read allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
select 'CLS-02 schema assertions completed' as test_result;
rollback;
