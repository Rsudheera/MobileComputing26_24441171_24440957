-- MSG-01.2: bounded rendering and synthetic previews, no dispatch.
-- Internal renderer consumes trusted business-event values; never expose
-- arbitrary rendering payloads or real recipient data through a public RPC.

-- Estimate standard GSM-7 (including extension table) or Unicode UTF-16
-- segmentation. No provider contract: routing/encoding/UDH can differ.
create function app_private.estimate_sms_segments(message_body text)
returns jsonb language plpgsql immutable security invoker set search_path='' as $$
declare ch text; cp integer; pos integer; units integer:=0; width integer; sizes integer[]:=array[]::integer[];
 gsm boolean:=true; encoding text; capacity integer; segments integer:=1; used integer:=0;
 -- GSM basic alphabet non-ASCII characters; ASCII exceptions handled below.
 extra_basic constant text:='£¥èéùìòÇØøÅåΔΦΓΛΩΠΨΣΘΞÆæßÉ¤¡ÄÖÑÜ§¿äöñüà';
 extra_extension constant text:='^{}' || chr(92) || '[~]|€';
begin
 if message_body is null or length(message_body) not between 1 and 4000 or message_body ~ '[[:cntrl:]]' then
 raise exception 'Invalid SMS body' using errcode='22023',detail='INVALID_NOTIFICATION_VALUES'; end if;
 for pos in 1..length(message_body) loop
 ch:=substr(message_body,pos,1); cp:=ascii(ch);
 if strpos(extra_extension,ch)>0 then width:=2;
 elsif strpos(extra_basic,ch)>0 or (cp between 32 and 126 and ch<>'`') then width:=1;
 else gsm:=false; exit; end if;
 sizes:=array_append(sizes,width);
 end loop;
 if gsm then encoding:='GSM_7'; capacity:=160;
 else
 encoding:='UNICODE_UTF16'; capacity:=70; sizes:=array[]::integer[];
 for pos in 1..length(message_body) loop
 cp:=ascii(substr(message_body,pos,1));
 sizes:=array_append(sizes,case when cp>65535 then 2 else 1 end);
 end loop;
 end if;
 select coalesce(sum(x),0)::integer into units from unnest(sizes) x;
 if units>capacity then
 capacity:=case when gsm then 153 else 67 end;
 foreach width in array sizes loop
 if used+width>capacity then segments:=segments+1; used:=0; end if;
 used:=used+width;
 end loop;
 end if;
 return jsonb_build_object('encoding_estimate',encoding,'encoding_units',units,'character_count',length(message_body),
 'estimated_segments',segments,'segment_capacity_units',capacity,'provider_verified',false);
end $$;
revoke all on function app_private.estimate_sms_segments(text) from public,anon,authenticated;

create function app_private.render_notification_template(target_event_type text, target_version integer, field_values jsonb)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare t app_private.notification_templates%rowtype; supplied text[]; expected text[]; field_name text; value_text text; rendered text; max_length integer;
begin
 if target_event_type is null or target_event_type not in ('PAYMENT_CONFIRMED','SESSION_CANCELLED','SESSION_RESCHEDULED','ATTENDANCE_PRESENT','ATTENDANCE_ABSENT')
 or (target_version is not null and target_version<1) then
 raise exception 'Invalid notification template' using errcode='22023',detail='INVALID_NOTIFICATION_TEMPLATE'; end if;
 select x.* into t from app_private.notification_templates x
 where x.event_type=target_event_type and (target_version is null or x.version=target_version)
 order by x.version desc limit 1;
 if not found then raise exception 'Template version not found' using errcode='22023',detail='NOTIFICATION_TEMPLATE_NOT_FOUND'; end if;
 if field_values is null or jsonb_typeof(field_values)<>'object' then
 raise exception 'Invalid notification values' using errcode='22023',detail='INVALID_NOTIFICATION_VALUES'; end if;
 select array_agg(k order by k) into supplied from jsonb_object_keys(field_values) k;
 select array_agg(k order by k) into expected from unnest(t.required_fields) k;
 if supplied is distinct from expected then
 raise exception 'Exact notification fields required' using errcode='22023',detail='INVALID_NOTIFICATION_VALUES'; end if;
 rendered:=t.body;
 foreach field_name in array t.required_fields loop
 value_text:=field_values->>field_name;
 max_length:=case field_name when 'class_period_summary' then 3000 when 'institute_name' then 200 when 'student_name' then 200 when 'class_name' then 200 else 100 end;
 if jsonb_typeof(field_values->field_name) is distinct from 'string' or value_text is null
 or length(value_text) not between 1 and max_length or value_text<>btrim(value_text)
 or value_text ~ '[[:cntrl:]{}]' then
 raise exception 'Invalid notification field' using errcode='22023',detail='INVALID_NOTIFICATION_VALUES'; end if;
 if field_name='receipt_number' and value_text !~ '^RCPT-[0-9A-F]{32}$' then
 raise exception 'Invalid receipt number' using errcode='22023',detail='INVALID_NOTIFICATION_VALUES'; end if;
 if field_name='amount_lkr' then
 if value_text !~ '^[0-9]{1,12}[.][0-9]{2}$' then
 raise exception 'Invalid payment amount' using errcode='22023',detail='INVALID_NOTIFICATION_VALUES'; end if;
 if value_text::numeric<=0 then
 raise exception 'Positive payment required' using errcode='22023',detail='INVALID_NOTIFICATION_VALUES'; end if;
 end if;
 -- Values may not contain braces, so no recursive placeholder expansion.
 rendered:=replace(rendered,'{{'||field_name||'}}',value_text);
 end loop;
 if rendered ~ '[{}]' then raise exception 'Unresolved template' using errcode='22023',detail='INVALID_NOTIFICATION_TEMPLATE'; end if;
 return jsonb_build_object('event_type',t.event_type,'template_version',t.version,'channel',t.channel,
 'language_code',t.language_code,'body',rendered,'sms',app_private.estimate_sms_segments(rendered));
end $$;
revoke all on function app_private.render_notification_template(text,integer,jsonb) from public,anon,authenticated;

-- Public preview is intentionally synthetic-only: no caller-provided values,
-- recipient IDs, phone numbers, real names or user-supplied message text.
create function app_private.preview_notification_template(target_institute_id uuid,target_event_type text,target_version integer default null)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare values_json jsonb; result jsonb; prefs jsonb;
begin
 perform app_private.lock_people_actor(target_institute_id,'NOTIFICATION_MANAGE');
 values_json:=case target_event_type
 when 'PAYMENT_CONFIRMED' then jsonb_build_object('institute_name','Example Institute','receipt_number','RCPT-00000000000000000000000000000001','amount_lkr','4000.00',
 'class_period_summary','Mathematics (Dec 2026); Science (Dec 2026)','payment_date','14 Dec 2026')
 when 'SESSION_CANCELLED' then jsonb_build_object('institute_name','Example Institute','class_name','Mathematics','old_schedule','18 Dec 2026, 4:00 PM')
 when 'SESSION_RESCHEDULED' then jsonb_build_object('institute_name','Example Institute','class_name','Mathematics','old_schedule','18 Dec 2026, 4:00 PM','new_schedule','19 Dec 2026, 5:00 PM')
 when 'ATTENDANCE_PRESENT' then jsonb_build_object('institute_name','Example Institute','student_name','Example Student','class_name','Mathematics','session_date','14 Dec 2026','check_in_time','3:55 PM')
 when 'ATTENDANCE_ABSENT' then jsonb_build_object('institute_name','Example Institute','student_name','Example Student','class_name','Mathematics','session_date','14 Dec 2026')
 end;
 result:=app_private.render_notification_template(target_event_type,target_version,values_json);
 prefs:=app_private.resolve_notification_preferences(target_institute_id);
 return result||jsonb_build_object('institute_id',target_institute_id,'status','PREVIEW','synthetic',true,'binding',false,'queued',false,
 'provider_ready',false,'delivery_activation','NOT_CONFIGURED','preference_version',(prefs->>'version')::integer,
 'notification_enabled',case target_event_type when 'ATTENDANCE_PRESENT' then (prefs->>'attendance_present_enabled')::boolean
 when 'ATTENDANCE_ABSENT' then (prefs->>'attendance_absent_enabled')::boolean else true end);
end $$;
revoke all on function app_private.preview_notification_template(uuid,text,integer) from public,anon,authenticated;
grant execute on function app_private.preview_notification_template(uuid,text,integer) to authenticated;
create function public.preview_notification_template(target_institute_id uuid,target_event_type text,target_version integer default null)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.preview_notification_template(target_institute_id,target_event_type,target_version)
$$;
revoke all on function public.preview_notification_template(uuid,text,integer) from public,anon,authenticated;
grant execute on function public.preview_notification_template(uuid,text,integer) to authenticated;
