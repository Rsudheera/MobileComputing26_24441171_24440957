-- PAY-04.3: revalidate live session and user after institute/membership lock waits.
-- Shared private helper; no public signature/grant or ledger schema change.
create or replace function app_private.lock_people_actor(target_institute uuid, required_permission text)
returns uuid language plpgsql volatile security invoker set search_path='' as $$
declare caller uuid:=auth.uid(); sid uuid; actor uuid;
begin
 if caller is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' or not app_private.has_permission(target_institute,required_permission) then raise exception 'Not authorized' using errcode='42501'; end if;
 begin sid:=(auth.jwt()->>'session_id')::uuid; exception when invalid_text_representation then raise exception 'Not authorized' using errcode='42501'; end;
 if sid is null or not exists(select 1 from auth.sessions s where s.id=sid and s.user_id=caller and (s.not_after is null or s.not_after>clock_timestamp()))
 or not exists(select 1 from auth.users u where u.id=caller and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=clock_timestamp())) then raise exception 'Active session required' using errcode='42501'; end if;
 perform 1 from public.institutes i where i.id=target_institute and i.status='ACTIVE' for update;
 if not found then raise exception 'Not authorized' using errcode='42501'; end if;
 select m.id into actor from public.institute_memberships m where m.institute_id=target_institute and m.user_id=caller and m.status='ACTIVE' for update;
 if not found or not app_private.has_permission(target_institute,required_permission) then raise exception 'Not authorized' using errcode='42501'; end if;
 -- READ COMMITTED: obtain a fresh session/user view after any lock wait.
 if sid is null or not exists(select 1 from auth.sessions s where s.id=sid and s.user_id=caller and (s.not_after is null or s.not_after>clock_timestamp()))
 or not exists(select 1 from auth.users u where u.id=caller and u.email_confirmed_at is not null and not coalesce(u.is_anonymous,false) and (u.banned_until is null or u.banned_until<=clock_timestamp())) then raise exception 'Active session required' using errcode='42501'; end if;
 return actor;
end $$;
revoke all on function app_private.lock_people_actor(uuid,text) from public,anon,authenticated;

