-- CI-only substitute for the minimal Supabase Auth database surface.
-- Never apply this file to hosted Supabase or a shared database.
-- Claims are simulated; this is not a JWT-signature or HTTP/API test.
do $$
begin
  if current_database() <> 'cls02_ci' or to_regnamespace('auth') is not null then
    raise exception 'CI bootstrap requires a fresh cls02_ci database';
  end if;
end $$;
create role anon nologin;
create role authenticated nologin;
create schema auth;
create table auth.users (
  id uuid primary key,
  email text not null,
  email_confirmed_at timestamptz,
  is_anonymous boolean not null default false,
  banned_until timestamptz
);
create table auth.sessions (
  id uuid primary key,
  user_id uuid not null references auth.users(id),
  created_at timestamptz not null default now(),
  not_after timestamptz
);
create function auth.jwt() returns jsonb
language sql stable set search_path='' as $$
  select coalesce(nullif(current_setting('request.jwt.claims',true),'')::jsonb,'{}'::jsonb)
$$;
create function auth.uid() returns uuid
language sql stable set search_path='' as $$
  select coalesce(nullif(current_setting('request.jwt.claim.sub',true),''),
                  auth.jwt()->>'sub')::uuid
$$;
grant usage on schema auth to anon,authenticated;
grant execute on function auth.jwt(),auth.uid() to anon,authenticated;
revoke all on auth.users,auth.sessions from public,anon,authenticated;
insert into auth.users(id,email,email_confirmed_at)
values ('00000000-0000-0000-0000-000000000001','cls02-ci@example.invalid',now());
insert into auth.sessions(id,user_id)
values ('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001');
