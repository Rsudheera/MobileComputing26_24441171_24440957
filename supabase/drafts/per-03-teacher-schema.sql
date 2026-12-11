-- PER-03.1: teacher directory schema review candidate.
-- Apply only after peer review with a migration-aware runner.
-- Depends on AUTH-04 authorization and AUTH-05 RLS.
-- No teacher account, class assignment, or write API is introduced here.

-- An optional list of subjects uses a one-dimensional array of trimmed labels.
-- Only trusted writers need this constraint helper; it does not bypass RLS.
create function app_private.valid_teacher_subjects(subject_list text[])
returns boolean
language sql immutable security invoker set search_path='' as $$
  select case
    when subject_list is null then true
    when coalesce(array_ndims(subject_list),1)<>1
      or coalesce(array_lower(subject_list,1),1)<>1
      or cardinality(subject_list)>30 then false
    else not exists (
      select 1 from pg_catalog.unnest(subject_list) as s(label)
      where s.label is null or s.label<>btrim(s.label)
        or length(s.label) not between 1 and 120
    )
  end
$$;
revoke all on function app_private.valid_teacher_subjects(text[]) from public,anon,authenticated;

create table public.teachers (
  id uuid primary key default gen_random_uuid(),
  institute_id uuid not null references public.institutes(id) on delete restrict,
  teacher_code text not null
    check(length(teacher_code) between 1 and 50 and teacher_code=upper(btrim(teacher_code))),
  full_name text not null
    check(length(full_name) between 1 and 200 and full_name=btrim(full_name)),
  phone_e164 text
    check(phone_e164 is null or phone_e164 ~ '^\+[1-9][0-9]{7,14}$'),
  email text
    check(email is null or (
      length(email)<=254 and email=btrim(email)
      and email ~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$'
    )),
  subjects text[] check(app_private.valid_teacher_subjects(subjects)),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique(institute_id,teacher_code),
  -- Composite candidate key supports future tenant-safe assignment references.
  unique(institute_id,id),
  check(updated_at>=created_at)
);

create index teachers_institute_active_idx on public.teachers(institute_id,active);

-- Full teacher records include personal contact details. Initially, only
-- active institute owners can read their own directory (including inactive
-- records). Restricted staff need a separately reviewed limited projection.
-- Teacher records have no auth.users relationship or login access.
alter table public.teachers enable row level security;
revoke all on table public.teachers from public,anon,authenticated;
grant select on table public.teachers to authenticated;

create policy teachers_owner_read on public.teachers
  for select to authenticated
  using (app_private.is_owner_admin(institute_id));

-- No client write grants or policies, even for owners.
-- PER-03.2 will normalize local contact input, write through an audited
-- owner-authorized transactional RPC, and update updated_at on mutations.
-- PER-03.3 adds effective-dated assignments; do not hard-delete teachers.
