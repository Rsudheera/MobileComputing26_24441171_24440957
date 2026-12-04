-- Hosted development only, after approved policy migration.
-- Substitute three distinct confirmed disposable Auth IDs privately; never commit actual IDs.
-- All fixtures rolled back. Do not run under a production connection.
begin;
do $$
declare
 a uuid := '00000000-0000-0000-0000-000000000001';
 b uuid := '00000000-0000-0000-0000-000000000002';
 c uuid := '00000000-0000-0000-0000-000000000003';
 ia uuid; ib uuid; ma uuid; mb uuid; sa uuid;
begin
 if a=b or b=c or a=c or (select count(*) from auth.users where id in(a,b,c) and email_confirmed_at is not null and not coalesce(is_anonymous,false))<>3 then
   raise exception 'Three distinct confirmed disposable identities required';
 end if;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('AUTH05-'||gen_random_uuid(),'Synthetic A','Synthetic','a@example.invalid','000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('AUTH05-'||gen_random_uuid(),'Synthetic B','Synthetic','b@example.invalid','000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,a,'OWNER_ADMIN','ACTIVE',now()) returning id into ma;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ib,b,'OWNER_ADMIN','ACTIVE',now()) returning id into mb;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,b,'ADMIN_STAFF','ACTIVE',now()) returning id into sa;
 insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,sa,'PAYMENT_RECORD',ma);
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,reason)
 values(ia,ma,'SYNTHETIC','institute_membership',sa,'Hidden A'),(ib,mb,'SYNTHETIC','institute_membership',mb,'Hidden B');
 -- Config values are test fixtures, never actual credentials.
 perform set_config('auth05.a',a::text,true); perform set_config('auth05.b',b::text,true); perform set_config('auth05.c',c::text,true);
 perform set_config('auth05.ia',ia::text,true); perform set_config('auth05.ib',ib::text,true); perform set_config('auth05.sa',sa::text,true);
end $$;
set local role authenticated;
do $$
declare a uuid:=current_setting('auth05.a')::uuid; b uuid:=current_setting('auth05.b')::uuid; c uuid:=current_setting('auth05.c')::uuid;
 ia uuid:=current_setting('auth05.ia')::uuid; ib uuid:=current_setting('auth05.ib')::uuid; sa uuid:=current_setting('auth05.sa')::uuid;
begin
 if current_user <> 'authenticated' then raise exception 'Wrong test role'; end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','is_anonymous',false)::text,true);
 if (select count(id) from public.institutes where id in(ia,ib))<>1 or not exists(select id from public.institutes where id=ia) then raise exception 'Owner institute scope failed'; end if;
 if (select count(id) from public.institute_memberships where institute_id in(ia,ib))<>2 or exists(select id from public.institute_memberships where institute_id=ib) then raise exception 'Owner membership scope failed'; end if;
 if (select count(membership_id) from public.membership_permissions where institute_id in(ia,ib))<>1 then raise exception 'Owner grant visibility failed'; end if;
 if (select count(id) from public.audit_events where institute_id in(ia,ib))<>1 or exists(select id from public.audit_events where institute_id=ib) then raise exception 'Owner audit scope failed'; end if;
 begin perform contact_email from public.institutes where id=ia; raise exception 'Contact leaked'; exception when insufficient_privilege then null; end;
 begin perform reason from public.audit_events where institute_id=ia; raise exception 'Audit reason leaked'; exception when insufficient_privilege then null; end;
 begin update public.institutes set name='Unauthorized' where id=ia; raise exception 'Direct institute update allowed'; exception when insufficient_privilege then null; end;
 begin delete from public.audit_events where institute_id=ia; raise exception 'Direct audit delete allowed'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','is_anonymous',false)::text,true);
 if (select count(id) from public.institutes where id in(ia,ib))<>2 then raise exception 'Multi-institute scope failed'; end if;
 if (select count(id) from public.institute_memberships where institute_id=ia)<>1 or not exists(select id from public.institute_memberships where id=sa) then raise exception 'Staff self visibility failed'; end if;
 if (select count(membership_id) from public.membership_permissions where institute_id=ia)<>1 or exists(select id from public.audit_events where institute_id=ia) then raise exception 'Staff grant/audit visibility failed'; end if;
 if not exists(select id from public.audit_events where institute_id=ib) then raise exception 'Separate owner authority failed'; end if;
 begin update public.institute_memberships set role='OWNER_ADMIN' where id=sa; raise exception 'Self escalation allowed'; exception when insufficient_privilege then null; end;
 begin insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,sa,'REPORT_EXPORT',sa); raise exception 'Direct grant allowed'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',c::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',c,'role','authenticated','is_anonymous',false,'user_metadata',jsonb_build_object('role','OWNER_ADMIN'))::text,true);
 if exists(select id from public.institutes where id in(ia,ib)) or exists(select id from public.institute_memberships where institute_id in(ia,ib)) or exists(select membership_id from public.membership_permissions where institute_id in(ia,ib)) or exists(select id from public.audit_events where institute_id in(ia,ib)) then raise exception 'Unassigned identity gained access'; end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','is_anonymous',true)::text,true);
 if exists(select id from public.institutes where id in(ia,ib)) then raise exception 'Anonymous identity gained access'; end if;
end $$;
reset role;
-- Simulate trusted backend state changes; use the same staff identity on subsequent restricted reads.
delete from public.membership_permissions where membership_id=current_setting('auth05.sa')::uuid and permission_code='PAYMENT_RECORD';
set local role authenticated;
do $$
declare b uuid:=current_setting('auth05.b')::uuid; ia uuid:=current_setting('auth05.ia')::uuid;
begin
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','is_anonymous',false)::text,true);
 if exists(select membership_id from public.membership_permissions where institute_id=ia) or app_private.has_permission(ia,'PAYMENT_RECORD') then raise exception 'Revocation not visible'; end if;
end $$;
reset role;
update public.institute_memberships set status='DEACTIVATED',deactivated_at=now() where id=current_setting('auth05.sa')::uuid;
update public.institutes set status='SUSPENDED' where id=current_setting('auth05.ib')::uuid;
set local role authenticated;
do $$
declare ia uuid:=current_setting('auth05.ia')::uuid; ib uuid:=current_setting('auth05.ib')::uuid;
begin
 if exists(select id from public.institutes where id in(ia,ib)) or exists(select id from public.institute_memberships where institute_id in(ia,ib)) or exists(select membership_id from public.membership_permissions where institute_id in(ia,ib)) or exists(select id from public.audit_events where institute_id in(ia,ib)) then raise exception 'Deactivation/suspension failed'; end if;
end $$;
reset role;
set local role anon;
do $$
begin
 begin perform id from public.institutes; raise exception 'Anonymous table read allowed'; exception when insufficient_privilege then null; end;
 begin perform id from public.audit_events; raise exception 'Anonymous audit read allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
select 'AUTH-05 restricted-role assertions completed' as test_result;
rollback;
