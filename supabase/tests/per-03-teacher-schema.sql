-- PER-03.1 rollback-only isolated PostgreSQL CI regression.
-- Synthetic auth rows exist only inside the transaction in cls02_ci.
begin;
do $$
declare
  owner_a uuid:='00000000-0000-0000-0000-000000000001';
  owner_b uuid:=gen_random_uuid(); outsider uuid:=gen_random_uuid();
  ia uuid; ib uuid; ic uuid; id_ uuid; ta uuid; tb uuid;
begin
  if current_database()<>'cls02_ci' then raise exception 'PER-03 CI-only test'; end if;
  if not exists(select 1 from auth.users where id=owner_a) then raise exception 'CI auth bootstrap missing'; end if;
  insert into auth.users(id,email,email_confirmed_at) values
    (owner_b,'teacher-owner-b@example.invalid',now()),(outsider,'teacher-outsider@example.invalid',now());
  insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
    values('TCH-'||gen_random_uuid(),'Synthetic Teacher A','Synthetic','a@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ia;
  insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
    values('TCH-'||gen_random_uuid(),'Synthetic Teacher B','Synthetic','b@example.invalid','+94700000000','Synthetic',now(),now()) returning id into ib;
  insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at,status)
    values('TCH-'||gen_random_uuid(),'Synthetic Teacher Suspended','Synthetic','c@example.invalid','+94700000000','Synthetic',now(),now(),'SUSPENDED') returning id into ic;
  insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
    values('TCH-'||gen_random_uuid(),'Synthetic Teacher Deactivated','Synthetic','d@example.invalid','+94700000000','Synthetic',now(),now()) returning id into id_;
  insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values
    (ia,owner_a,'OWNER_ADMIN','ACTIVE',now()),(ib,owner_b,'OWNER_ADMIN','ACTIVE',now()),
    (ib,owner_a,'ADMIN_STAFF','ACTIVE',now()),(ic,owner_a,'OWNER_ADMIN','ACTIVE',now());
  insert into public.institute_memberships(institute_id,user_id,role,status,activated_at,deactivated_at)
    values(id_,owner_a,'OWNER_ADMIN','DEACTIVATED',now(),now());
  insert into public.teachers(institute_id,teacher_code,full_name,phone_e164,email,subjects)
    values(ia,'T-001','Synthetic Mathematics','+94712345678','teacher@example.invalid',array['Mathematics','Science']) returning id into ta;
  insert into public.teachers(institute_id,teacher_code,full_name,phone_e164,active)
    values(ia,'T-002','Synthetic Inactive','+94712345678',false);
  insert into public.teachers(institute_id,teacher_code,full_name)
    values(ib,'T-001','Synthetic Foreign Teacher') returning id into tb;
  insert into public.teachers(institute_id,teacher_code,full_name) values
    (ic,'T-001','Synthetic Suspended Teacher'),(id_,'T-001','Synthetic Deactivated Teacher');
  if not exists(select 1 from public.teachers where id=ta and active and cardinality(subjects)=2 and created_at=updated_at) then
    raise exception 'Teacher default or subjects failed'; end if;
  if not exists(select 1 from public.teachers where id=tb and phone_e164 is null and email is null and subjects is null) then
    raise exception 'Nullable contacts failed'; end if;
  begin insert into public.teachers(institute_id,teacher_code,full_name) values(ia,'T-001','Duplicate'); raise exception 'Duplicate teacher code accepted'; exception when unique_violation then null; end;
  begin insert into public.teachers(institute_id,teacher_code,full_name) values(ia,'t-003','Lowercase'); raise exception 'Noncanonical code accepted'; exception when check_violation then null; end;
  begin insert into public.teachers(institute_id,teacher_code,full_name) values(ia,'','Blank code'); raise exception 'Blank code accepted'; exception when check_violation then null; end;
  begin insert into public.teachers(institute_id,teacher_code,full_name) values(ia,'T-003',' '); raise exception 'Blank name accepted'; exception when check_violation then null; end;
  begin insert into public.teachers(institute_id,teacher_code,full_name,phone_e164) values(ia,'T-003','Synthetic','0712345678'); raise exception 'Non-normalized phone accepted'; exception when check_violation then null; end;
  begin insert into public.teachers(institute_id,teacher_code,full_name,email) values(ia,'T-003','Synthetic','invalid@'); raise exception 'Invalid email accepted'; exception when check_violation then null; end;
  begin insert into public.teachers(institute_id,teacher_code,full_name,subjects) values(ia,'T-003','Synthetic',array[' ']); raise exception 'Blank subject accepted'; exception when check_violation then null; end;
  begin insert into public.teachers(institute_id,teacher_code,full_name,subjects) values(ia,'T-003','Synthetic',array['Math',null]); raise exception 'Null subject accepted'; exception when check_violation then null; end;
  begin insert into public.teachers(institute_id,teacher_code,full_name,subjects) values(ia,'T-003','Synthetic',array[['Math','Science']]); raise exception 'Multidimensional subjects accepted'; exception when check_violation then null; end;
  begin insert into public.teachers(institute_id,teacher_code,full_name,subjects) values(ia,'T-003','Synthetic',array_fill('Math'::text,array[31])); raise exception 'Oversized subjects accepted'; exception when check_violation then null; end;
  begin insert into public.teachers(institute_id,teacher_code,full_name) values(gen_random_uuid(),'T-003','Synthetic'); raise exception 'Missing institute accepted'; exception when foreign_key_violation then null; end;
  perform set_config('teacher_test.a',owner_a::text,true);
  perform set_config('teacher_test.b',owner_b::text,true);
  perform set_config('teacher_test.outsider',outsider::text,true);
  perform set_config('teacher_test.ia',ia::text,true);
  perform set_config('teacher_test.ib',ib::text,true);
  perform set_config('teacher_test.ta',ta::text,true);
  perform set_config('teacher_test.tb',tb::text,true);
end $$;

set local role authenticated;
do $$
declare
  a uuid:=current_setting('teacher_test.a')::uuid;
  b uuid:=current_setting('teacher_test.b')::uuid;
  outsider uuid:=current_setting('teacher_test.outsider')::uuid;
  ia uuid:=current_setting('teacher_test.ia')::uuid;
  ib uuid:=current_setting('teacher_test.ib')::uuid;
  ta uuid:=current_setting('teacher_test.ta')::uuid;
  tb uuid:=current_setting('teacher_test.tb')::uuid;
begin
  perform set_config('request.jwt.claim.sub',a::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','is_anonymous',false)::text,true);
  if (select count(*) from public.teachers)<>2 or
     not exists(select 1 from public.teachers where id=ta and active and phone_e164='+94712345678') or
     not exists(select 1 from public.teachers where institute_id=ia and not active) or
     exists(select 1 from public.teachers where institute_id<>ia) then
    raise exception 'Owner A directory or staff/suspended/deactivated isolation failed'; end if;
  begin insert into public.teachers(institute_id,teacher_code,full_name) values(ia,'T-003','Denied'); raise exception 'Owner direct INSERT allowed'; exception when insufficient_privilege then null; end;
  begin update public.teachers set active=false where id=ta; raise exception 'Owner direct UPDATE allowed'; exception when insufficient_privilege then null; end;
  begin delete from public.teachers where id=ta; raise exception 'Owner direct DELETE allowed'; exception when insufficient_privilege then null; end;
  perform set_config('request.jwt.claim.sub',b::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','is_anonymous',false)::text,true);
  if (select count(*) from public.teachers)<>1 or not exists(select 1 from public.teachers where id=tb and institute_id=ib) or exists(select 1 from public.teachers where id=ta) then
    raise exception 'Owner B reciprocal isolation failed'; end if;
  perform set_config('request.jwt.claim.sub',outsider::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',outsider,'role','authenticated','is_anonymous',false)::text,true);
  if exists(select 1 from public.teachers) then raise exception 'Nonmember read allowed'; end if;
  perform set_config('request.jwt.claim.sub',a::text,true);
  perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','is_anonymous',true)::text,true);
  if exists(select 1 from public.teachers) then raise exception 'Anonymous authenticated claim read allowed'; end if;
end $$;
reset role;
set local role anon;
do $$ begin
  begin perform 1 from public.teachers; raise exception 'Anon SELECT allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;

do $$ begin
  if not (select relrowsecurity from pg_class where oid='public.teachers'::regclass)
    or not has_table_privilege('authenticated','public.teachers','SELECT')
    or has_table_privilege('authenticated','public.teachers','INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
    or has_table_privilege('anon','public.teachers','SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
    or has_function_privilege('authenticated','app_private.valid_teacher_subjects(text[])','EXECUTE')
    or has_function_privilege('anon','app_private.valid_teacher_subjects(text[])','EXECUTE')
    then raise exception 'Unexpected teacher table/helper access privileges'; end if;
end $$;
select 'PER-03.1 teacher schema assertions completed' as test_result;
rollback;
do $$ begin
  if exists(select 1 from public.teachers) then raise exception 'Teacher fixtures persisted'; end if;
end $$;
select 'PER-03.1 teacher rollback verified' as test_result;
