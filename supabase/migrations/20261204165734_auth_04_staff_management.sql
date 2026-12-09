-- Reviewed candidate; deploy through migration-aware workflow after approval.
create table public.audit_events (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null references public.institutes(id) on delete restrict,
 actor_membership_id uuid,
 action text not null,
 entity_type text not null,
 entity_id uuid,
 reason text,
 before_data jsonb,
 after_data jsonb,
 request_id text,
 created_at timestamptz not null default now(),
 foreign key (institute_id,actor_membership_id) references public.institute_memberships(institute_id,id) on delete restrict
);
create index audit_events_institute_created_idx on public.audit_events(institute_id,created_at);
alter table public.audit_events enable row level security;
revoke all on public.audit_events from public, anon, authenticated;

-- Internal only: authenticated execution for future reviewed API adapter.
-- All staff mutations serialize on institute row; future suspension/owner lifecycle must use same lock order.
create function app_private.manage_staff(
 target_institute_id uuid, target_user_id uuid, operation text,
 requested_permission text default null, change_reason text default null, correlation_id text default null
) returns uuid language plpgsql security definer set search_path = '' as $$
declare
 caller uuid := auth.uid();
 actor public.institute_memberships%rowtype;
 staff public.institute_memberships%rowtype;
 changed integer;
 before_state jsonb;
 after_state jsonb;
begin
 if caller is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' then
   raise exception 'Not authorized' using errcode='42501';
 end if;
 if not app_private.is_owner_admin(target_institute_id) then
   raise exception 'Not authorized' using errcode='42501';
 end if;
 perform 1 from public.institutes i where i.id=target_institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Not authorized' using errcode='42501'; end if;
 select m.* into actor from public.institute_memberships m where m.institute_id=target_institute_id
   and m.user_id=caller and m.role='OWNER_ADMIN' and m.status='ACTIVE' for update;
 if not found or target_user_id is null or target_user_id=caller then
   raise exception 'Not authorized' using errcode='42501';
 end if;
 if operation is null or operation not in ('INVITE','GRANT','REVOKE','DEACTIVATE') then
   raise exception 'Unsupported staff operation' using errcode='22023';
 end if;
 if change_reason is null or length(btrim(change_reason)) not between 1 and 500
   or length(coalesce(correlation_id,''))>128 then
   raise exception 'Reason required (1-500 characters); correlation ID max 128' using errcode='22023';
 end if;
 if operation in ('GRANT','REVOKE') then
   if requested_permission is null or requested_permission not in ('ENROLMENT_MANAGE','PAYMENT_RECORD','ATTENDANCE_RECORD','REPORT_VIEW','REPORT_EXPORT','RECIPIENT_MANAGE','NOTIFICATION_MANAGE') then
     raise exception 'Permission not assignable' using errcode='22023';
   end if;
 elsif requested_permission is not null then
   raise exception 'Unexpected permission' using errcode='22023';
 end if;
 select m.* into staff from public.institute_memberships m where m.institute_id=target_institute_id and m.user_id=target_user_id for update;
 if operation='INVITE' then
   if found then raise exception 'Membership already exists' using errcode='23505'; end if;
   if not exists(select 1 from auth.users u where u.id=target_user_id and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false)) then
     raise exception 'Eligible identity required' using errcode='22023';
   end if;
   insert into public.institute_memberships(institute_id,user_id,role,status,invited_by_membership_id)
   values(target_institute_id,target_user_id,'ADMIN_STAFF','INVITED',actor.id) returning * into staff;
   after_state := jsonb_build_object('role','ADMIN_STAFF','status','INVITED');
 else
   if staff.id is null or staff.role<>'ADMIN_STAFF' then raise exception 'Not authorized' using errcode='42501'; end if;
   if operation='DEACTIVATE' then
     if staff.status='DEACTIVATED' then return staff.id; end if;
     before_state := jsonb_build_object('status',staff.status);
     update public.institute_memberships set status='DEACTIVATED',deactivated_at=now() where id=staff.id;
     after_state := jsonb_build_object('status','DEACTIVATED');
   else
     if staff.status<>'ACTIVE' then raise exception 'Active staff required' using errcode='22023'; end if;
     if operation='GRANT' then
       insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id)
       values(target_institute_id,staff.id,requested_permission,actor.id) on conflict(membership_id,permission_code) do nothing;
       get diagnostics changed=row_count;
       if changed=0 then return staff.id; end if;
       after_state := jsonb_build_object('permission_code',requested_permission);
     else
       delete from public.membership_permissions p where p.institute_id=target_institute_id and p.membership_id=staff.id and p.permission_code=requested_permission;
       get diagnostics changed=row_count;
       if changed=0 then return staff.id; end if;
       before_state := jsonb_build_object('permission_code',requested_permission);
     end if;
   end if;
 end if;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,reason,before_data,after_data,request_id)
 values(target_institute_id,actor.id,'STAFF_'||operation,'institute_membership',staff.id,btrim(change_reason),before_state,after_state,correlation_id);
 return staff.id;
end $$;

create function app_private.accept_staff_invitation(target_institute_id uuid)
returns uuid language plpgsql security definer set search_path = '' as $$
declare
 caller uuid := auth.uid();
 staff public.institute_memberships%rowtype;
begin
 if caller is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' then raise exception 'Not authorized' using errcode='42501'; end if;
 perform 1 from public.institutes i where i.id=target_institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Not authorized' using errcode='42501'; end if;
 select m.* into staff from public.institute_memberships m where m.institute_id=target_institute_id and m.user_id=caller and m.role='ADMIN_STAFF' for update;
 if not found or staff.status<>'INVITED' or not exists(select 1 from auth.users u where u.id=caller and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false)) then
   raise exception 'Not authorized' using errcode='42501';
 end if;
 update public.institute_memberships set status='ACTIVE',activated_at=now(),deactivated_at=null where id=staff.id;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,staff.id,'STAFF_ACCEPT','institute_membership',staff.id,jsonb_build_object('status','INVITED'),jsonb_build_object('status','ACTIVE'));
 return staff.id;
end $$;
revoke all on function app_private.manage_staff(uuid,uuid,text,text,text,text), app_private.accept_staff_invitation(uuid) from public,anon,authenticated;
grant execute on function app_private.manage_staff(uuid,uuid,text,text,text,text), app_private.accept_staff_invitation(uuid) to authenticated;
-- No public RPC, direct client table access, or email invitations in this candidate.
