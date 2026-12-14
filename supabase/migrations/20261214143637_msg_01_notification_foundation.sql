-- MSG-01.1: English SMS template catalog and owner-managed preferences.
-- No notification dispatch, event hooks, recipient changes or institute backfill.
-- Existing public.institutes.notification_preferences remains canonical.
create table app_private.notification_templates (
 event_type text not null check(event_type in ('PAYMENT_CONFIRMED','SESSION_CANCELLED','SESSION_RESCHEDULED','ATTENDANCE_PRESENT','ATTENDANCE_ABSENT')),
 version integer not null check(version>0),
 channel text not null default 'SMS' check(channel='SMS'),
 language_code text not null default 'en' check(language_code='en'),
 body text not null check(length(body) between 1 and 480 and body=btrim(body) and body ~ '^[ -~]+$'),
 required_fields text[] not null,
 created_at timestamptz not null default clock_timestamp() check(isfinite(created_at)),
 primary key(event_type,version),
 check(required_fields=case event_type
 when 'PAYMENT_CONFIRMED' then array['institute_name','receipt_number','amount_lkr','class_period_summary','payment_date']
 when 'SESSION_CANCELLED' then array['institute_name','class_name','old_schedule']
 when 'SESSION_RESCHEDULED' then array['institute_name','class_name','old_schedule','new_schedule']
 when 'ATTENDANCE_PRESENT' then array['institute_name','student_name','class_name','session_date','check_in_time']
 when 'ATTENDANCE_ABSENT' then array['institute_name','student_name','class_name','session_date']
 end)
);
alter table app_private.notification_templates enable row level security;
revoke all on app_private.notification_templates from public,anon,authenticated;

-- Ensure the exact set of required placeholders is present, no unknown or
-- malformed brace tokens. This is not a renderer or a provider length check.
create function app_private.validate_notification_template() returns trigger
language plpgsql security invoker set search_path='' as $$
declare fields text[]; remainder text;
begin
 select coalesce(array_agg(distinct m[1] order by m[1]),array[]::text[]) into fields
 from regexp_matches(new.body,'[{][{]([a-z_]+)[}][}]','g') as m;
 remainder:=regexp_replace(new.body,'[{][{][a-z_]+[}][}]','','g');
 if remainder ~ '[{}]' or fields is distinct from (select array_agg(distinct x order by x) from unnest(new.required_fields) x) then
 raise exception 'Invalid notification template placeholders' using errcode='23514',detail='INVALID_NOTIFICATION_TEMPLATE'; end if;
 return new;
end $$;
revoke all on function app_private.validate_notification_template() from public,anon,authenticated;
create trigger validate_notification_template before insert on app_private.notification_templates for each row execute function app_private.validate_notification_template();
create function app_private.reject_notification_template_change() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 raise exception 'Notification template versions are immutable' using errcode='55000';
end $$;
revoke all on function app_private.reject_notification_template_change() from public,anon,authenticated;
create trigger reject_notification_template_change before update or delete on app_private.notification_templates for each row execute function app_private.reject_notification_template_change();
create trigger reject_notification_template_truncate before truncate on app_private.notification_templates for each statement execute function app_private.reject_notification_template_change();

insert into app_private.notification_templates(event_type,version,body,required_fields) values
 ('PAYMENT_CONFIRMED',1,'{{institute_name}}: Payment received. Receipt {{receipt_number}}; LKR {{amount_lkr}}; {{class_period_summary}}; payment date {{payment_date}}.',array['institute_name','receipt_number','amount_lkr','class_period_summary','payment_date']),
 ('SESSION_CANCELLED',1,'{{institute_name}}: {{class_name}} session scheduled for {{old_schedule}} is cancelled.',array['institute_name','class_name','old_schedule']),
 ('SESSION_RESCHEDULED',1,'{{institute_name}}: {{class_name}} session moved from {{old_schedule}} to {{new_schedule}}.',array['institute_name','class_name','old_schedule','new_schedule']),
 ('ATTENDANCE_PRESENT',1,'{{institute_name}}: {{student_name}} checked in to {{class_name}} on {{session_date}} at {{check_in_time}}.',array['institute_name','student_name','class_name','session_date','check_in_time']),
 ('ATTENDANCE_ABSENT',1,'{{institute_name}}: {{student_name}} was recorded absent for {{class_name}} on {{session_date}} after session finalization.',array['institute_name','student_name','class_name','session_date']);

-- Namespace reserved for this feature; preserve unrelated preference keys.
-- Existing deployments with incompatible data fail migration, not silently reset.
alter table public.institutes add constraint institutes_notification_preferences_object_check
 check(jsonb_typeof(notification_preferences)='object');
alter table public.institutes add constraint institutes_notification_sms_v1_check check(
 not (notification_preferences?'sms_v1') or
 coalesce(
 jsonb_typeof(notification_preferences->'sms_v1')='object'
 and (notification_preferences->'sms_v1') ?& array['version','attendance_present_enabled','attendance_absent_enabled','requested_sms_sender']
 and ((notification_preferences->'sms_v1')-array['version','attendance_present_enabled','attendance_absent_enabled','requested_sms_sender'])='{}'::jsonb
 and jsonb_typeof(notification_preferences->'sms_v1'->'version')='number'
 and (notification_preferences->'sms_v1'->>'version') ~ '^[1-9][0-9]{0,8}$'
 and jsonb_typeof(notification_preferences->'sms_v1'->'attendance_present_enabled')='boolean'
 and jsonb_typeof(notification_preferences->'sms_v1'->'attendance_absent_enabled')='boolean'
 and (notification_preferences->'sms_v1'->'requested_sms_sender'='null'::jsonb or
 (jsonb_typeof(notification_preferences->'sms_v1'->'requested_sms_sender')='string'
 and (notification_preferences->'sms_v1'->>'requested_sms_sender') ~ '^[A-Za-z][A-Za-z0-9 ]{0,10}$'
 and (notification_preferences->'sms_v1'->>'requested_sms_sender')=btrim(notification_preferences->'sms_v1'->>'requested_sms_sender'))),false));
create function app_private.resolve_notification_preferences(i uuid) returns jsonb
language sql stable security invoker set search_path='' as $$
 select coalesce(x.notification_preferences->'sms_v1',
 jsonb_build_object('version',0,'attendance_present_enabled',false,'attendance_absent_enabled',false,'requested_sms_sender',null))
 ||jsonb_build_object('payment_sms_enabled',true,'class_change_sms_enabled',true,'delivery_activation','NOT_CONFIGURED','language_code','en')
 from public.institutes x where x.id=i
$$;
revoke all on function app_private.resolve_notification_preferences(uuid) from public,anon,authenticated;

create function app_private.get_notification_configuration(target_institute_id uuid) returns jsonb
language plpgsql volatile security definer set search_path='' as $$
declare prefs jsonb; templates jsonb;
begin
 perform app_private.lock_people_actor(target_institute_id,'NOTIFICATION_MANAGE');
 prefs:=app_private.resolve_notification_preferences(target_institute_id);
 select coalesce(jsonb_agg(to_jsonb(t) order by t.event_type),'[]'::jsonb) into templates
 from (select distinct on(event_type) event_type,version,channel,language_code,body,required_fields
 from app_private.notification_templates order by event_type,version desc) t;
 return jsonb_build_object('institute_id',target_institute_id,'preferences',prefs,'templates',templates,
 'can_edit_preferences',app_private.is_owner_admin(target_institute_id),'provider_ready',false);
end $$;
create function app_private.set_notification_preferences(target_institute_id uuid,expected_version integer,attendance_present_enabled boolean,attendance_absent_enabled boolean,requested_sms_sender text default null)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; before_prefs jsonb; after_prefs jsonb; sender text; v integer;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'INSTITUTE_SETTINGS');
 sender:=nullif(btrim(requested_sms_sender),'');
 if expected_version is null or expected_version not between 0 and 999999999 or attendance_present_enabled is null or attendance_absent_enabled is null
 or (requested_sms_sender is not null and requested_sms_sender ~ '[[:cntrl:]]')
 or (sender is not null and sender !~ '^[A-Za-z][A-Za-z0-9 ]{0,10}$') then
 raise exception 'Invalid notification preferences' using errcode='22023',detail='INVALID_NOTIFICATION_PREFERENCES'; end if;
 before_prefs:=app_private.resolve_notification_preferences(target_institute_id);
 v:=(before_prefs->>'version')::integer;
 if expected_version<>v then return jsonb_build_object('status','VERSION_CHANGED','created',false,'preferences',before_prefs); end if;
 if (before_prefs->>'attendance_present_enabled')::boolean=attendance_present_enabled
 and (before_prefs->>'attendance_absent_enabled')::boolean=attendance_absent_enabled
 and (before_prefs->>'requested_sms_sender') is not distinct from sender then
 return jsonb_build_object('status','NO_CHANGE','created',false,'preferences',before_prefs); end if;
 if v=999999999 then raise exception 'Notification preference version exhausted' using errcode='22023'; end if;
 update public.institutes i set notification_preferences=jsonb_set(i.notification_preferences,array['sms_v1'],
 jsonb_build_object('version',v+1,'attendance_present_enabled',attendance_present_enabled,'attendance_absent_enabled',attendance_absent_enabled,'requested_sms_sender',sender),true),
 updated_at=clock_timestamp() where i.id=target_institute_id;
 after_prefs:=app_private.resolve_notification_preferences(target_institute_id);
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'SET_NOTIFICATION_PREFERENCES','institutes',target_institute_id,before_prefs,after_prefs);
 return jsonb_build_object('status','UPDATED','created',true,'preferences',after_prefs);
end $$;
revoke all on function app_private.get_notification_configuration(uuid),app_private.set_notification_preferences(uuid,integer,boolean,boolean,text) from public,anon,authenticated;
grant execute on function app_private.get_notification_configuration(uuid),app_private.set_notification_preferences(uuid,integer,boolean,boolean,text) to authenticated;
create function public.get_notification_configuration(target_institute_id uuid) returns jsonb
language sql volatile security invoker set search_path='' as $$
 select app_private.get_notification_configuration(target_institute_id)
$$;
create function public.set_notification_preferences(target_institute_id uuid,expected_version integer,attendance_present_enabled boolean,attendance_absent_enabled boolean,requested_sms_sender text default null)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.set_notification_preferences(target_institute_id,expected_version,attendance_present_enabled,attendance_absent_enabled,requested_sms_sender)
$$;
revoke all on function public.get_notification_configuration(uuid),public.set_notification_preferences(uuid,integer,boolean,boolean,text) from public,anon,authenticated;
grant execute on function public.get_notification_configuration(uuid),public.set_notification_preferences(uuid,integer,boolean,boolean,text) to authenticated;
