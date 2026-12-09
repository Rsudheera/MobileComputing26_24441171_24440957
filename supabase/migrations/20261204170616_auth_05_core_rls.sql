-- AUTH-05 core read policy candidate; apply only after review via migration-aware workflow.
-- Existing AUTH-04 helpers in app_private must remain outside exposed API schemas.
-- No direct client writes, including to audit history.
alter table public.institutes enable row level security;
alter table public.institute_memberships enable row level security;
alter table public.membership_permissions enable row level security;
alter table public.audit_events enable row level security;
revoke all on public.institutes,public.institute_memberships,public.membership_permissions,public.audit_events from public,anon,authenticated;

-- Limit shared institute fields; contact/terms/branding/configuration need a separately reviewed owner workflow.
grant select (id,institute_code,name,timezone,status,logo_storage_path) on public.institutes to authenticated;
grant select on public.institute_memberships,public.membership_permissions to authenticated;
-- Audit reasons, payloads and correlation IDs can contain sensitive details; expose metadata only for now.
grant select (id,institute_id,actor_membership_id,action,entity_type,entity_id,created_at) on public.audit_events to authenticated;

create policy institutes_active_member_read on public.institutes
 for select to authenticated using (app_private.is_active_member(id));
create policy memberships_owner_or_self_read on public.institute_memberships
 for select to authenticated using (
   app_private.is_owner_admin(institute_id)
   or id=app_private.current_membership_id(institute_id)
 );
create policy permissions_owner_or_self_read on public.membership_permissions
 for select to authenticated using (
   app_private.is_owner_admin(institute_id)
   or membership_id=app_private.current_membership_id(institute_id)
 );
create policy audit_owner_read on public.audit_events
 for select to authenticated using (app_private.is_owner_admin(institute_id));
-- Invited/deactivated memberships have no operational self-read; invite discovery is a separate narrow endpoint.
-- Owner sees member history only for an active institute in which they are an active owner.
-- No INSERT, UPDATE, DELETE, TRUNCATE, REFERENCES or TRIGGER grants/policies for clients.
