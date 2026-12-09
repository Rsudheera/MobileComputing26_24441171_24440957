-- Run after approved migration. Substitute two existing confirmed disposable identities privately.
begin;
do $$
declare
 a uuid := '00000000-0000-0000-0000-000000000001';
 b uuid := '00000000-0000-0000-0000-000000000002';
 ia uuid; ib uuid; ma uuid; mb uuid; staff uuid; n integer;
begin
 if a=b or (select count(*) from auth.users where id in(a,b) and email_confirmed_at is not null)<>2 then raise exception 'Two confirmed test identities required'; end if;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('AUTH04-'||gen_random_uuid(),'Synthetic A','Synthetic','a@example.invalid','000','Synthetic',now(),now()) returning id into ia;
 insert into public.institutes(institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values('AUTH04-'||gen_random_uuid(),'Synthetic B','Synthetic','b@example.invalid','000','Synthetic',now(),now()) returning id into ib;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ia,a,'OWNER_ADMIN','ACTIVE',now()) returning id into ma;
 insert into public.institute_memberships(institute_id,user_id,role,status,activated_at) values(ib,b,'OWNER_ADMIN','ACTIVE',now()) returning id into mb;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','is_anonymous',false)::text,true);
 staff := app_private.manage_staff(ia,b,'INVITE',null,'Synthetic invitation');
 begin
   perform app_private.manage_staff(ib,a,'INVITE',null,'Foreign institute');
   raise exception 'Cross-tenant invitation allowed';
 exception when insufficient_privilege then null; end;
 begin
   perform app_private.manage_staff(ia,a,'DEACTIVATE',null,'Self');
   raise exception 'Owner self mutation allowed';
 exception when insufficient_privilege then null; end;
 begin
   perform app_private.manage_staff(ia,b,'GRANT','PAYMENT_RECORD','Before acceptance');
   raise exception 'Invited staff granted permission';
 exception when invalid_parameter_value then null; end;
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','is_anonymous',false)::text,true);
 if app_private.is_active_member(ia) then raise exception 'Invitation granted access'; end if;
 -- Separate mutation and stable read into distinct SQL statements (snapshot visibility).
 if app_private.accept_staff_invitation(ia)<>staff then raise exception 'Acceptance returned wrong membership'; end if;
 if not app_private.is_active_member(ia) then raise exception 'Acceptance did not activate membership'; end if;
 begin
   perform app_private.manage_staff(ia,b,'GRANT','PAYMENT_RECORD','Self grant');
   raise exception 'Staff escalated';
 exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','is_anonymous',false)::text,true);
 begin
   perform app_private.manage_staff(ia,b,'GRANT','STAFF_MANAGE','Owner only');
   raise exception 'Owner authority delegated';
 exception when invalid_parameter_value then null; end;
 perform app_private.manage_staff(ia,b,'GRANT','PAYMENT_RECORD','Synthetic grant');
 perform app_private.manage_staff(ia,b,'GRANT','PAYMENT_RECORD','Duplicate grant');
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','is_anonymous',false)::text,true);
 if not app_private.has_permission(ia,'PAYMENT_RECORD') or app_private.has_permission(ia,'REPORT_EXPORT') then raise exception 'Grant scope failed'; end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','is_anonymous',false)::text,true);
 perform app_private.manage_staff(ia,b,'REVOKE','PAYMENT_RECORD','Synthetic revoke');
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','is_anonymous',false)::text,true);
 if app_private.has_permission(ia,'PAYMENT_RECORD') then raise exception 'Revocation failed'; end if;
 perform set_config('request.jwt.claim.sub',a::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',a,'role','authenticated','is_anonymous',false)::text,true);
 perform app_private.manage_staff(ia,b,'DEACTIVATE',null,'Synthetic deactivation');
 perform set_config('request.jwt.claim.sub',b::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',b,'role','authenticated','is_anonymous',false)::text,true);
 if app_private.is_active_member(ia) or not app_private.is_owner_admin(ib) then raise exception 'Scoped deactivation failed'; end if;
 select count(*) into n from public.audit_events where institute_id=ia and entity_id=staff;
 if n<>5 then raise exception 'Audit count mismatch: %',n; end if;
 if has_table_privilege('authenticated','public.audit_events','INSERT,UPDATE,DELETE') or has_table_privilege('anon','public.audit_events','SELECT') then raise exception 'Audit exposed'; end if;
 raise notice 'Staff lifecycle unit assertions passed';
end $$;
rollback;
