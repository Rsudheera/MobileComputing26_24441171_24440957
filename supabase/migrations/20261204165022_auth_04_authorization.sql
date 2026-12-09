-- AUTH-04 review candidate. NOT a migration; promote with approved migration-aware runner.
-- No public client access until AUTH-05 policies and tests are reviewed.
create schema if not exists app_private;
revoke all on schema app_private from public, anon, authenticated;
grant usage on schema app_private to authenticated;

create table public.institutes (
  id uuid primary key default gen_random_uuid(),
  institute_code text not null unique check (btrim(institute_code) <> ''),
  name text not null check (btrim(name) <> ''),
  contact_person_name text not null,
  contact_email text not null,
  contact_phone text not null,
  address text not null,
  timezone text not null default 'Asia/Colombo',
  status text not null default 'ACTIVE' check (status in ('ACTIVE','SUSPENDED')),
  logo_storage_path text,
  receipt_branding jsonb,
  card_branding jsonb,
  notification_preferences jsonb not null default '{}'::jsonb,
  terms_accepted_at timestamptz not null,
  contact_verified_at timestamptz not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table public.institute_memberships (
  id uuid primary key default gen_random_uuid(),
  institute_id uuid not null references public.institutes(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  role text not null check (role in ('OWNER_ADMIN','ADMIN_STAFF')),
  status text not null default 'INVITED' check (status in ('INVITED','ACTIVE','DEACTIVATED')),
  invited_by_membership_id uuid,
  activated_at timestamptz,
  deactivated_at timestamptz,
  created_at timestamptz not null default now(),
  unique (institute_id,user_id),
  unique (institute_id,id),
  foreign key (institute_id,invited_by_membership_id) references public.institute_memberships(institute_id,id),
  check (status <> 'ACTIVE' or (activated_at is not null and deactivated_at is null)),
  check (status <> 'DEACTIVATED' or deactivated_at is not null),
  check (status <> 'INVITED' or (activated_at is null and deactivated_at is null))
);
create index institute_memberships_user_status_idx on public.institute_memberships(user_id,status);
create table public.membership_permissions (
  institute_id uuid not null,
  membership_id uuid not null,
  permission_code text not null check (permission_code in (
    'ENROLMENT_MANAGE','PAYMENT_RECORD','ATTENDANCE_RECORD','REPORT_VIEW','REPORT_EXPORT',
    'RECIPIENT_MANAGE','NOTIFICATION_MANAGE','STAFF_MANAGE','INSTITUTE_SETTINGS'
  )),
  granted_by_membership_id uuid not null,
  granted_at timestamptz not null default now(),
  primary key (membership_id,permission_code),
  foreign key (institute_id,membership_id) references public.institute_memberships(institute_id,id) on delete restrict,
  foreign key (institute_id,granted_by_membership_id) references public.institute_memberships(institute_id,id) on delete restrict,
  check (membership_id <> granted_by_membership_id),
  -- Owner-only powers are implicit; do not delegate them in Phase 1 baseline.
  check (permission_code not in ('STAFF_MANAGE','INSTITUTE_SETTINGS'))
);
create index membership_permissions_grantor_idx on public.membership_permissions(institute_id,granted_by_membership_id);

alter table public.institutes enable row level security;
alter table public.institute_memberships enable row level security;
alter table public.membership_permissions enable row level security;
revoke all on table public.institutes, public.institute_memberships, public.membership_permissions from public, anon, authenticated;
-- No client-facing table grants or policies in AUTH-04; future AUTH-05 adds explicit least-privilege grants.
-- Privileged provisioning and audited staff mutations are not implemented by these tables.

create function app_private.current_membership_id(target_institute_id uuid)
returns uuid
language sql stable security definer
set search_path = ''
as $$
  select m.id from public.institute_memberships m
  join public.institutes i on i.id=m.institute_id
  where m.institute_id=target_institute_id and m.user_id=(select auth.uid())
    and (select auth.uid()) is not null
    and m.status='ACTIVE' and i.status='ACTIVE'
    and coalesce((select auth.jwt()->>'is_anonymous'),'false') <> 'true'
$$;
create function app_private.is_active_member(target_institute_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$ select app_private.current_membership_id(target_institute_id) is not null $$;
create function app_private.is_owner_admin(target_institute_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $$
  select exists(select 1 from public.institute_memberships m
    where m.id=app_private.current_membership_id(target_institute_id) and m.role='OWNER_ADMIN')
$$;
create function app_private.has_permission(target_institute_id uuid, requested_permission text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select coalesce(requested_permission in (
    'ENROLMENT_MANAGE','PAYMENT_RECORD','ATTENDANCE_RECORD','REPORT_VIEW','REPORT_EXPORT',
    'RECIPIENT_MANAGE','NOTIFICATION_MANAGE','STAFF_MANAGE','INSTITUTE_SETTINGS'
  ),false) and exists(
    select 1 from public.institute_memberships m
    where m.id=app_private.current_membership_id(target_institute_id)
    and (m.role='OWNER_ADMIN' or (m.role='ADMIN_STAFF'
      and requested_permission not in ('STAFF_MANAGE','INSTITUTE_SETTINGS')
      and exists(select 1 from public.membership_permissions p
        where p.institute_id=m.institute_id and p.membership_id=m.id and p.permission_code=requested_permission)))
  )
$$;
revoke all on function app_private.current_membership_id(uuid), app_private.is_active_member(uuid), app_private.is_owner_admin(uuid), app_private.has_permission(uuid,text) from public, anon, authenticated;
grant execute on function app_private.current_membership_id(uuid), app_private.is_active_member(uuid), app_private.is_owner_admin(uuid), app_private.has_permission(uuid,text) to authenticated;
-- Keep app_private out of exposed API schemas. Review function ownership and inherited grants before application.
