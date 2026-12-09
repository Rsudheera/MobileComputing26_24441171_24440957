-- AUTH-04 unit test plan (run only after reviewed migration on dev).
-- Requires two existing disposable confirmed auth users. Never insert into auth.users.
-- Replace placeholders in a private SQL session; do not commit IDs.
-- All synthetic application rows are rolled back. Assertions fail closed.
begin;
do $$
declare
 a uuid := '00000000-0000-0000-0000-000000000001';
 b uuid := '00000000-0000-0000-0000-000000000002';
 ia uuid; ib uuid; ma uuid; mb uuid; sa uuid;
begin
 if a=b or not exists(select 1 from auth.users where id=a and email_confirmed_at is not null)
 or not exists(select 1 from auth.users where id=b and email_confirmed_at is not null) then
   raise exception 'Replace placeholders with two distinct confirmed disposable test identities';
 end if;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values ('AUTH04-'||gen_random_uuid(),'Synthetic A','Synthetic','a@example.invalid','000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values ('AUTH04-'||gen_random_uuid(),'Synthetic B','Synthetic','b@example.invalid','000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,a,'OWNER_ADMIN','ACTIVE',now()) returning id into ma;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ib,b,'OWNER_ADMIN','ACTIVE',now()) returning id into mb;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at,invited_by_membership_id) values(ia,b,'ADMIN_STAFF','ACTIVE',now(),ma) returning id into sa;
 insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,sa,'PAYMENT_RECORD',ma),(ia,sa,'REPORT_VIEW',ma);
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','is_anonymous',false)::text,true);
 if not app_private.is_owner_admin(ia) or app_private.is_active_member(ib) or not app_private.has_permission(ia,'STAFF_MANAGE') or app_private.has_permission(ia,'UNKNOWN') then raise exception 'Owner isolation or permission failed'; end if;
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','is_anonymous',false)::text,true);
 if not app_private.has_permission(ia,'PAYMENT_RECORD') or not app_private.has_permission(ia,'REPORT_VIEW') or app_private.has_permission(ia,'REPORT_EXPORT') or app_private.has_permission(ia,'STAFF_MANAGE') or not app_private.is_owner_admin(ib) then raise exception 'Staff isolation or permission failed'; end if;
 -- Simulate committed state change logically in the same rollback-only test; HTTP next-request test still required.
 delete from public.membership_permissions where membership_id=sa and permission_code='PAYMENT_RECORD';
 if app_private.has_permission(ia,'PAYMENT_RECORD') then raise exception 'Revocation failed'; end if;
 update public.institute_memberships set status='DEACTIVATED',deactivated_at=now() where id=sa;
 if app_private.is_active_member(ia) or app_private.has_permission(ia,'REPORT_VIEW') or app_private.current_membership_id(ia) is not null then raise exception 'Deactivation failed'; end if;
 update public.institutes set status='SUSPENDED' where id=ib;
 if app_private.is_active_member(ib) or app_private.has_permission(ib,'PAYMENT_RECORD') then raise exception 'Suspension failed'; end if;
 begin
   insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,sa,'ATTENDANCE_RECORD',mb);
   raise exception 'Cross-tenant grantor accepted';
 exception when foreign_key_violation then null;
 end;
 begin
   insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id) values(ia,sa,'STAFF_MANAGE',ma);
   raise exception 'Owner-only permission accepted';
 exception when check_violation then null;
 end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','is_anonymous',true)::text,true);
 if app_private.is_active_member(ia) then raise exception 'Anonymous identity accepted'; end if;
 perform set_config('request.jwt.claim.sub','',true);
 perform set_config('request.jwt.claims','{}',true);
 if app_private.is_active_member(ia) then raise exception 'Missing identity accepted'; end if;
 if has_table_privilege('authenticated','public.institutes','SELECT') or has_table_privilege('authenticated','public.institute_memberships','INSERT') or has_table_privilege('authenticated','public.membership_permissions','INSERT') or has_table_privilege('anon','public.institute_memberships','SELECT') then raise exception 'Unexpected client grant'; end if;
 raise notice 'AUTH-04 foundation assertions passed; no HTTP/RLS policy claims';
end $$;
rollback;
