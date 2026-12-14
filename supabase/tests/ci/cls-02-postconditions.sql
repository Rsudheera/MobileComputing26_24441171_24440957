-- CI-only checks after the rollback suite; fail if application fixtures persisted.
do $$
begin
  if current_database() <> 'cls02_ci' then raise exception 'Not the CI database'; end if;
  if exists(select 1 from public.institutes)
     or exists(select 1 from public.institute_memberships)
     or exists(select 1 from public.classes)
     or exists(select 1 from public.class_fee_settings)
     or exists(select 1 from public.class_schedule_rules)
     or exists(select 1 from public.sessions)
     or exists(select 1 from public.session_change_history)
     or exists(select 1 from public.audit_events)
     or exists(select 1 from app_private.class_card_tokens)
     or exists(select 1 from app_private.attendance_records)
     or exists(select 1 from app_private.session_finalizations)
     or exists(select 1 from app_private.attendance_corrections) then
    raise exception 'CLS-02 test fixtures were not rolled back';
  end if;
  if (select count(*) from app_private.notification_templates) <> 5
     or exists(select 1 from app_private.notification_templates where version<>1 or language_code<>'en' or channel<>'SMS')
     or has_table_privilege('anon','app_private.notification_templates','SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
     or has_table_privilege('authenticated','app_private.notification_templates','SELECT,INSERT,UPDATE,DELETE,TRUNCATE') then
    raise exception 'Unexpected notification catalog or client grants';
  end if;
  if (select count(*) from auth.users) <> 1 or (select count(*) from auth.sessions) <> 1 then
    raise exception 'Unexpected CI auth fixture count';
  end if;
  if has_function_privilege('anon','public.class_operation(uuid,text,jsonb)','EXECUTE')
     or has_function_privilege('anon','app_private.class_operation(uuid,text,jsonb)','EXECUTE')
     or not has_function_privilege('authenticated','public.class_operation(uuid,text,jsonb)','EXECUTE')
     or not has_function_privilege('authenticated','app_private.class_operation(uuid,text,jsonb)','EXECUTE') then
    raise exception 'Unexpected class RPC execute privileges';
  end if;
  if (select prosecdef from pg_proc where oid='public.class_operation(uuid,text,jsonb)'::regprocedure)
     or not (select prosecdef from pg_proc where oid='app_private.class_operation(uuid,text,jsonb)'::regprocedure) then
    raise exception 'Unexpected RPC security mode';
  end if;
  if exists(
    select 1 from pg_class c join pg_namespace n on n.oid=c.relnamespace
    where n.nspname='public'
      and c.relname in ('classes','class_fee_settings','class_schedule_rules','sessions','session_change_history')
      and (not c.relrowsecurity
        or has_table_privilege('authenticated',c.oid,'INSERT')
        or has_table_privilege('authenticated',c.oid,'UPDATE')
        or has_table_privilege('authenticated',c.oid,'DELETE'))
  ) then raise exception 'Unexpected RLS or client write privileges'; end if;
end $$;
select 'CLS-02 rollback and privilege assertions completed' as test_result;
