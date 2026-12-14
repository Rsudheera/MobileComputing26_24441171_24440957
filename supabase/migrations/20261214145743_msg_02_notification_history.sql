-- MSG-02.2: tenant-scoped delivery history; no external I/O or writes.
-- Stable internal projection replaced by MSG-03 when attempt/status ledger exists.
create view app_private.notification_delivery_state with (security_invoker=true) as
select d.institute_id,d.id as delivery_id,d.initial_status as delivery_status,
 d.initial_failure_code as failure_code,d.initial_attempt_count as attempt_count,
 d.initial_provider_reference as provider_reference,d.captured_at as status_at
from app_private.notification_deliveries d;
revoke all on app_private.notification_delivery_state from public,anon,authenticated;
create index notification_deliveries_history_idx on app_private.notification_deliveries(institute_id,captured_at desc,id);

-- Keep message content, full destination, contact IDs and permission actors private.
create function app_private.notification_history_rows(target_institute_id uuid)
returns table(delivery_id uuid,event_id uuid,event_type text,source_id uuid,student_id uuid,
 student_code text,student_name text,channel text,recipient_type text,permission_status text,
 destination_masked text,template_version integer,preference_version integer,notification_enabled boolean,
 occurred_at timestamptz,captured_at timestamptz,delivery_status text,failure_code text,
 attempt_count integer,provider_reference text,status_at timestamptz)
language sql stable security invoker set search_path='' as $$
 select d.id,e.id,e.event_type,e.source_id,d.student_id,s.student_code,s.full_name,d.channel,
 d.recipient_snapshot->>'recipient_type',d.recipient_snapshot->>'permission_status',
 case when d.destination is not null then '***'||right(d.destination,4) end,
 e.template_version,e.preference_version,e.notification_enabled,e.occurred_at,d.captured_at,
 st.delivery_status,st.failure_code,st.attempt_count,st.provider_reference,st.status_at
 from app_private.notification_deliveries d
 join app_private.notification_events e on e.institute_id=d.institute_id and e.id=d.event_id
 join public.students s on s.institute_id=d.institute_id and s.id=d.student_id
 join app_private.notification_delivery_state st on st.institute_id=d.institute_id and st.delivery_id=d.id
 where d.institute_id=target_institute_id
$$;
revoke all on function app_private.notification_history_rows(uuid) from public,anon,authenticated;

create function app_private.list_notification_history(target_institute_id uuid,from_date text,to_date_exclusive text,
 target_event_type text default null,status_filter text default 'ALL',target_student_id uuid default null,
 target_source_id uuid default null,after_captured_at timestamptz default null,after_delivery_id uuid default null,
 page_size integer default 50)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare d1 date; d2 date; tz text; lo timestamptz; hi timestamptz; result jsonb;
begin
 perform app_private.lock_people_actor(target_institute_id,'NOTIFICATION_MANAGE');
 if from_date is null or from_date !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
 or to_date_exclusive is null or to_date_exclusive !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
 raise exception 'Invalid notification date range' using errcode='22023',detail='INVALID_NOTIFICATION_FILTER'; end if;
 begin d1:=from_date::date; d2:=to_date_exclusive::date;
 exception when datetime_field_overflow or invalid_datetime_format then
 raise exception 'Invalid notification date range' using errcode='22023',detail='INVALID_NOTIFICATION_FILTER'; end;
 if d1<date '2000-01-01' or d2>date '2100-01-01' or d2<=d1 or d2-d1>366
 or (target_event_type is not null and target_event_type not in ('PAYMENT_CONFIRMED','SESSION_CANCELLED','SESSION_RESCHEDULED','ATTENDANCE_PRESENT','ATTENDANCE_ABSENT'))
 or status_filter is null or status_filter not in ('ALL','QUEUED','SENT','DELIVERED','FAILED','SUPPRESSED')
 or page_size is null or page_size not between 1 and 100
 or (after_captured_at is null)<>(after_delivery_id is null) then
 raise exception 'Invalid notification filter' using errcode='22023',detail='INVALID_NOTIFICATION_FILTER'; end if;
 select i.timezone into tz from public.institutes i where i.id=target_institute_id;
 lo:=d1::timestamp at time zone tz; hi:=d2::timestamp at time zone tz;
 if after_captured_at is not null and (not isfinite(after_captured_at) or after_captured_at<lo or after_captured_at>=hi) then
 raise exception 'Invalid notification cursor' using errcode='22023',detail='INVALID_NOTIFICATION_FILTER'; end if;
 -- Filters are not existence oracles: unknown/foreign student and source return empty.
 with matched as materialized (
 select h.* from app_private.notification_history_rows(target_institute_id) h
 where h.captured_at>=lo and h.captured_at<hi
 and (target_event_type is null or h.event_type=target_event_type)
 and (status_filter='ALL' or h.delivery_status=status_filter)
 and (target_student_id is null or h.student_id=target_student_id)
 and (target_source_id is null or h.source_id=target_source_id)
 ), windowed as (
 select m.* from matched m where after_captured_at is null or m.captured_at<after_captured_at
 or (m.captured_at=after_captured_at and m.delivery_id>after_delivery_id)
 order by m.captured_at desc,m.delivery_id limit (page_size+1)
 ), page as (select w.* from windowed w order by w.captured_at desc,w.delivery_id limit page_size),
 totals as (select count(*) as delivery_count,count(*) filter(where delivery_status='QUEUED') as queued_count,
 count(*) filter(where delivery_status='SENT') as sent_count,count(*) filter(where delivery_status='DELIVERED') as delivered_count,
 count(*) filter(where delivery_status='FAILED') as failed_count,count(*) filter(where delivery_status='SUPPRESSED') as suppressed_count from matched)
 select jsonb_build_object('institute_id',target_institute_id,'from_date',d1,'to_date_exclusive',d2,'timezone',tz,
 'date_basis','CAPTURED_AT','checked_at',clock_timestamp(),'summary',(select to_jsonb(t) from totals t),
 'items',coalesce((select jsonb_agg(to_jsonb(p) order by p.captured_at desc,p.delivery_id) from page p),'[]'::jsonb),
 'has_more',(select count(*)>page_size from windowed),
 'next_cursor',case when (select count(*)>page_size from windowed) then
 (select jsonb_build_object('after_captured_at',p.captured_at,'after_delivery_id',p.delivery_id)
 from page p order by p.captured_at asc,p.delivery_id desc limit 1) else null end)
 into result;
 return result;
end $$;
revoke all on function app_private.list_notification_history(uuid,text,text,text,text,uuid,uuid,timestamptz,uuid,integer) from public,anon,authenticated;
grant execute on function app_private.list_notification_history(uuid,text,text,text,text,uuid,uuid,timestamptz,uuid,integer) to authenticated;
create function public.list_notification_history(target_institute_id uuid,from_date text,to_date_exclusive text,
 target_event_type text default null,status_filter text default 'ALL',target_student_id uuid default null,
 target_source_id uuid default null,after_captured_at timestamptz default null,after_delivery_id uuid default null,
 page_size integer default 50)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.list_notification_history(target_institute_id,from_date,to_date_exclusive,target_event_type,status_filter,
 target_student_id,target_source_id,after_captured_at,after_delivery_id,page_size)
$$;
revoke all on function public.list_notification_history(uuid,text,text,text,text,uuid,uuid,timestamptz,uuid,integer) from public,anon,authenticated;
grant execute on function public.list_notification_history(uuid,text,text,text,text,uuid,uuid,timestamptz,uuid,integer) to authenticated;

create function app_private.get_notification_details(target_institute_id uuid,target_delivery_id uuid)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare result jsonb;
begin
 perform app_private.lock_people_actor(target_institute_id,'NOTIFICATION_MANAGE');
 if target_delivery_id is null then raise exception 'Notification delivery not found' using errcode='22023',detail='NOTIFICATION_NOT_FOUND'; end if;
 select to_jsonb(h)||jsonb_build_object('initial_status',d.initial_status,'initial_failure_code',d.initial_failure_code,
 'initial_attempt_count',d.initial_attempt_count,'sms',d.sms_metadata,
 'contact_verified_at',d.recipient_snapshot->'contact_verified_at','permission_recorded_at',d.recipient_snapshot->'permission_recorded_at')
 into result from app_private.notification_history_rows(target_institute_id) h
 join app_private.notification_deliveries d on d.institute_id=target_institute_id and d.id=h.delivery_id
 where h.delivery_id=target_delivery_id;
 if result is null then raise exception 'Notification delivery not found' using errcode='22023',detail='NOTIFICATION_NOT_FOUND'; end if;
 return result;
end $$;
revoke all on function app_private.get_notification_details(uuid,uuid) from public,anon,authenticated;
grant execute on function app_private.get_notification_details(uuid,uuid) to authenticated;
create function public.get_notification_details(target_institute_id uuid,target_delivery_id uuid)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.get_notification_details(target_institute_id,target_delivery_id)
$$;
revoke all on function public.get_notification_details(uuid,uuid) from public,anon,authenticated;
grant execute on function public.get_notification_details(uuid,uuid) to authenticated;
