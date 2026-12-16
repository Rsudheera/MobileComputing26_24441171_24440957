-- REP-01–05: read-only reporting; no new table grants or stored exports.
-- All privileged reads are tenant-scoped and use live session authorization.
create function app_private.report_projection(target_institute_id uuid,report_kind text,range_kind text,from_date text,to_date_exclusive text,target_class_id uuid,target_student_id uuid,target_session_id uuid,target_collector_membership_id uuid,fee_period_start date,method_filter text,page_offset integer,page_size integer,for_export boolean)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare tz text; nm text; ic text; today date; d1 date; d2 date; stamp timestamptz; lo timestamptz; hi timestamptz; result jsonb; definition text; cols jsonb;
begin
 perform app_private.lock_people_actor(target_institute_id,'REPORT_VIEW');
 if for_export then perform app_private.lock_people_actor(target_institute_id,'REPORT_EXPORT'); end if;
 select i.timezone,i.name,i.institute_code into tz,nm,ic from public.institutes i where i.id=target_institute_id;
 stamp:=clock_timestamp(); today:=(stamp at time zone tz)::date;
 if report_kind is null or report_kind not in ('COLLECTIONS','BALANCES','ATTENDANCE') or range_kind is null or range_kind not in ('WEEK','MONTH','CUSTOM')
 or for_export is null or page_size is null or page_size<1 or page_size>(case when for_export then 500 else 100 end) or page_offset is null or page_offset<0 or page_offset>1000000 or (for_export and page_offset<>0) then raise exception 'Invalid report parameters' using errcode='22023',detail='INVALID_REPORT_FILTER'; end if;
 if range_kind='CUSTOM' then
 if coalesce(from_date,'') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or coalesce(to_date_exclusive,'') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Date bounds required' using errcode='22023'; end if;
 d1:=from_date::date; d2:=to_date_exclusive::date;
 else
 if from_date is not null or to_date_exclusive is not null then raise exception 'Use CUSTOM for explicit dates' using errcode='22023'; end if;
 d1:=case when range_kind='WEEK' then date_trunc('week',today::timestamp)::date else date_trunc('month',today::timestamp)::date end;
 d2:=case when range_kind='WEEK' then d1+7 else (d1+interval '1 month')::date end;
 end if;
 if d1<date '2000-01-01' or d2>date '2100-01-01' or d2<=d1 or d2-d1>366 then raise exception 'Invalid report date range' using errcode='22023'; end if;
 if (target_class_id is not null and not exists(select 1 from public.classes c where c.institute_id=target_institute_id and c.id=target_class_id))
 or (target_student_id is not null and not exists(select 1 from public.students s where s.institute_id=target_institute_id and s.id=target_student_id))
 or (target_session_id is not null and not exists(select 1 from public.sessions s where s.institute_id=target_institute_id and s.id=target_session_id and (target_class_id is null or s.class_id=target_class_id)))
 or (target_collector_membership_id is not null and not exists(select 1 from public.institute_memberships m where m.institute_id=target_institute_id and m.id=target_collector_membership_id))
 or (fee_period_start is not null and (not isfinite(fee_period_start) or extract(day from fee_period_start)<>1 or fee_period_start<date '2000-01-01' or fee_period_start>=date '2100-01-01'))
 or (method_filter is not null and method_filter<>'CASH')
 or (report_kind<>'COLLECTIONS' and (target_collector_membership_id is not null or method_filter is not null))
 or (report_kind<>'ATTENDANCE' and target_session_id is not null)
 or (report_kind='ATTENDANCE' and fee_period_start is not null) then raise exception 'Invalid report filter' using errcode='22023',detail='INVALID_REPORT_FILTER'; end if;
 lo:=d1::timestamp at time zone tz; hi:=d2::timestamp at time zone tz;
 if report_kind='COLLECTIONS' then
 definition:='Cash collected in the local date range; one row per immutable allocation. Class and fee period filters count only matching allocations, not the entire receipt. Transaction count is distinct matching receipts.';
 cols:='["receipt_number","collected_at_local","student_code","student_name","class_code","class_name","fee_period_start","fee_period_end_exclusive","collector_membership_id","method","allocated_lkr"]'::jsonb;
 with rows as materialized (
 select a.id,t.id as tx,t.collected_at,a.amount,jsonb_build_object('receipt_number',t.receipt_number,'collected_at_local',to_char(t.collected_at at time zone tz,'YYYY-MM-DD HH24:MI:SS'),
 'student_code',s.student_code,'student_name',s.full_name,'class_code',c.class_code,'class_name',c.name,'fee_period_start',o.period_start,'fee_period_end_exclusive',o.period_end,
 'collector_membership_id',t.collected_by_membership_id,'method',t.method,'allocated_lkr',round(a.amount,2)::text) as item
 from public.payment_allocations a join public.payment_transactions t on t.institute_id=a.institute_id and t.student_id=a.student_id and t.id=a.transaction_id
 join public.fee_obligations o on o.institute_id=a.institute_id and o.student_id=a.student_id and o.id=a.obligation_id
 join public.students s on s.institute_id=a.institute_id and s.id=a.student_id join public.classes c on c.institute_id=o.institute_id and c.id=o.class_id
 where a.institute_id=target_institute_id and t.collected_at>=lo and t.collected_at<hi and (target_class_id is null or o.class_id=target_class_id) and (target_student_id is null or a.student_id=target_student_id)
 and (fee_period_start is null or o.period_start=fee_period_start) and (target_collector_membership_id is null or t.collected_by_membership_id=target_collector_membership_id) and (method_filter is null or t.method=method_filter)
 ), p as (select * from rows order by collected_at desc,id offset page_offset limit page_size)
 select jsonb_build_object('row_count',(select count(*) from rows),'summary',(select jsonb_build_object('transaction_count',count(distinct tx),'allocation_count',count(*),'collected_lkr',round(coalesce(sum(amount),0),2)::text) from rows),
 'items',coalesce((select jsonb_agg(item order by collected_at desc,id) from p),'[]'::jsonb)) into result;
 elsif report_kind='BALANCES' then
 definition:='Generated obligations whose coverage overlaps the selected local date range. Current settlement across all collection dates, not historical as-of balance. Full obligations are not prorated across weeks; do not add overlapping coverage reports. Missing obligations do not imply zero owed.';
 cols:='["student_code","student_name","class_code","class_name","fee_period_start","fee_period_end_exclusive","due_date","generated_lkr","paid_lkr","outstanding_lkr","settlement_status"]'::jsonb;
 with rows as materialized (
 select o.id,o.period_start,o.amount,coalesce(a.amount,0) as paid,jsonb_build_object('student_code',s.student_code,'student_name',s.full_name,'class_code',c.class_code,'class_name',c.name,
 'fee_period_start',o.period_start,'fee_period_end_exclusive',o.period_end,'due_date',o.due_date,'generated_lkr',round(o.amount,2)::text,'paid_lkr',round(coalesce(a.amount,0),2)::text,
 'outstanding_lkr',round(o.amount-coalesce(a.amount,0),2)::text,'settlement_status',case when o.amount=0 then 'ZERO_FEE' when a.id is not null then 'PAID' else 'UNPAID' end) as item
 from public.fee_obligations o join public.classes c on c.institute_id=o.institute_id and c.id=o.class_id join public.students s on s.institute_id=o.institute_id and s.id=o.student_id
 left join public.payment_allocations a on a.institute_id=o.institute_id and a.student_id=o.student_id and a.obligation_id=o.id
 where o.institute_id=target_institute_id and o.period_start<d2 and o.period_end>d1 and (target_class_id is null or o.class_id=target_class_id) and (target_student_id is null or o.student_id=target_student_id) and (fee_period_start is null or o.period_start=fee_period_start)
 ), p as (select * from rows order by period_start,id offset page_offset limit page_size)
 select jsonb_build_object('row_count',(select count(*) from rows),'summary',(select jsonb_build_object('obligation_count',count(*),'paid_count',count(*) filter(where amount>0 and paid=amount),'outstanding_count',count(*) filter(where amount>paid),'zero_fee_count',count(*) filter(where amount=0),'generated_lkr',round(coalesce(sum(amount),0),2)::text,'paid_lkr',round(coalesce(sum(paid),0),2)::text,'outstanding_lkr',round(coalesce(sum(amount-paid),0),2)::text) from rows),
 'items',coalesce((select jsonb_agg(item order by period_start,id) from p),'[]'::jsonb)) into result;
 else
 definition:='Attendance rate = effective Present / eligible finalized held student-session opportunities x 100. Frozen closure roster is authoritative; latest audited correction wins. Started incomplete registers separate, no inferred absences; cancelled/rescheduled and future sessions excluded. Empty finalized roster has no denominator.';
 cols:='["session_id","session_date","class_code","class_name","register_state","student_code","student_name","attendance_status","original_status","correction_version","date_eligible"]'::jsonb;
 with sessions as materialized (
 select s.*,f.id as closure_id,f.roster_manifest,c.class_code,c.name as class_name
 from public.sessions s join public.classes c on c.institute_id=s.institute_id and c.id=s.class_id
 left join app_private.session_finalizations f on f.institute_id=s.institute_id and f.session_id=s.id
 where s.institute_id=target_institute_id and s.session_date>=d1 and s.session_date<d2 and s.status in ('SCHEDULED','COMPLETED') and s.starts_at<=stamp
 and (target_class_id is null or s.class_id=target_class_id) and (target_session_id is null or s.id=target_session_id)
 ), roster as (
 select s.id as sid,(j->>'student_id')::uuid as student_id,true as eligible from sessions s cross join lateral jsonb_array_elements(s.roster_manifest) j where s.closure_id is not null
 union
 select s.id,e.student_id,true from sessions s join public.enrolments e on e.institute_id=s.institute_id and e.class_id=s.class_id and e.start_date<=s.session_date and (e.end_date is null or e.end_date>s.session_date) where s.closure_id is null
 union
 select s.id,a.student_id,false from sessions s join app_private.attendance_records a on a.institute_id=s.institute_id and a.session_id=s.id where s.closure_id is null and not exists(select 1 from public.enrolments e where e.institute_id=s.institute_id and e.class_id=s.class_id and e.student_id=a.student_id and e.start_date<=s.session_date and (e.end_date is null or e.end_date>s.session_date))
 ), rows as materialized (
 select s.id as sid,s.session_date,r.student_id,coalesce(r.eligible,false) as eligible,s.closure_id is not null as finalized,coalesce(k.to_status,a.status,'NOT_MARKED') as effective,
 jsonb_build_object('session_id',s.id,'session_date',s.session_date,'class_code',s.class_code,'class_name',s.class_name,'register_state',case when s.closure_id is not null then 'FINALIZED' else 'INCOMPLETE' end,'student_code',st.student_code,'student_name',st.full_name,
 'attendance_status',case when r.student_id is not null then coalesce(k.to_status,a.status,'NOT_MARKED') end,'original_status',case when r.student_id is not null then coalesce(a.status,'NOT_MARKED') end,'correction_version',coalesce(k.version,0),'date_eligible',coalesce(r.eligible,false)) as item
 from sessions s left join roster r on r.sid=s.id left join public.students st on st.institute_id=s.institute_id and st.id=r.student_id
 left join app_private.attendance_records a on a.institute_id=s.institute_id and a.session_id=s.id and a.student_id=r.student_id
 left join lateral (select x.to_status,x.version from app_private.attendance_corrections x where x.institute_id=s.institute_id and x.attendance_id=a.id order by x.version desc limit 1) k on true
 where target_student_id is null or r.student_id=target_student_id
 ), p as (select * from rows order by session_date,sid,student_id offset page_offset limit page_size), totals as (
 select count(distinct sid) filter(where finalized) as finalized_sessions,count(distinct sid) filter(where not finalized) as incomplete_sessions,count(*) filter(where finalized and eligible) as denominator,
 count(*) filter(where finalized and eligible and effective='PRESENT') as present_count,count(*) filter(where finalized and eligible and effective='ABSENT') as absent_count,
 count(*) filter(where not finalized and student_id is not null and effective='PRESENT') as incomplete_present_count,count(*) filter(where not finalized and eligible and effective='NOT_MARKED') as incomplete_not_marked_count from rows
 )
 select jsonb_build_object('row_count',(select count(*) from rows),'summary',(select to_jsonb(t)||jsonb_build_object('attendance_rate_percent',round(100.0*present_count/nullif(denominator,0),2)) from totals t),
 'items',coalesce((select jsonb_agg(item order by session_date,sid,student_id) from p),'[]'::jsonb)) into result;
 end if;
 if for_export and (result->>'row_count')::bigint>page_size then raise exception 'Narrow report filters before export' using errcode='22023',detail='REPORT_EXPORT_TOO_LARGE'; end if;
 return result||jsonb_build_object('schema_version',1,'report_kind',report_kind,'institute',jsonb_build_object('id',target_institute_id,'name',nm,'code',ic),'timezone',tz,'generated_at',stamp,'currency','LKR',
 'from_date',d1,'to_date_exclusive',d2,'definition',definition,'columns',cols,'filters',jsonb_build_object('range_kind',range_kind,'class_id',target_class_id,'student_id',target_student_id,'session_id',target_session_id,'collector_membership_id',target_collector_membership_id,'fee_period_start',fee_period_start,'method',method_filter),
 'has_more',(result->>'row_count')::bigint>page_offset+page_size,'next_offset',case when (result->>'row_count')::bigint>page_offset+page_size then page_offset+page_size end);
end $$;
revoke all on function app_private.report_projection(uuid,text,text,text,text,uuid,uuid,uuid,uuid,date,text,integer,integer,boolean) from public,anon,authenticated;
create function app_private.preview_institute_report(target_institute_id uuid,report_kind text,range_kind text default 'MONTH',from_date text default null,to_date_exclusive text default null,target_class_id uuid default null,target_student_id uuid default null,target_session_id uuid default null,target_collector_membership_id uuid default null,fee_period_start date default null,method_filter text default null,page_offset integer default 0,page_size integer default 50) returns jsonb language sql volatile security definer set search_path='' as $$ select app_private.report_projection(target_institute_id,report_kind,range_kind,from_date,to_date_exclusive,target_class_id,target_student_id,target_session_id,target_collector_membership_id,fee_period_start,method_filter,page_offset,page_size,false) $$;
revoke all on function app_private.preview_institute_report(uuid,text,text,text,text,uuid,uuid,uuid,uuid,date,text,integer,integer) from public,anon,authenticated;
grant execute on function app_private.preview_institute_report(uuid,text,text,text,text,uuid,uuid,uuid,uuid,date,text,integer,integer) to authenticated;
create function public.preview_institute_report(target_institute_id uuid,report_kind text,range_kind text default 'MONTH',from_date text default null,to_date_exclusive text default null,target_class_id uuid default null,target_student_id uuid default null,target_session_id uuid default null,target_collector_membership_id uuid default null,fee_period_start date default null,method_filter text default null,page_offset integer default 0,page_size integer default 50) returns jsonb language sql volatile security invoker set search_path='' as $$ select app_private.preview_institute_report(target_institute_id,report_kind,range_kind,from_date,to_date_exclusive,target_class_id,target_student_id,target_session_id,target_collector_membership_id,fee_period_start,method_filter,page_offset,page_size) $$;
revoke all on function public.preview_institute_report(uuid,text,text,text,text,uuid,uuid,uuid,uuid,date,text,integer,integer) from public,anon,authenticated;
grant execute on function public.preview_institute_report(uuid,text,text,text,text,uuid,uuid,uuid,uuid,date,text,integer,integer) to authenticated;
create function app_private.get_institute_report_export(target_institute_id uuid,report_kind text,range_kind text default 'MONTH',from_date text default null,to_date_exclusive text default null,target_class_id uuid default null,target_student_id uuid default null,target_session_id uuid default null,target_collector_membership_id uuid default null,fee_period_start date default null,method_filter text default null) returns jsonb language sql volatile security definer set search_path='' as $$ select app_private.report_projection(target_institute_id,report_kind,range_kind,from_date,to_date_exclusive,target_class_id,target_student_id,target_session_id,target_collector_membership_id,fee_period_start,method_filter,0,500,true) $$;
revoke all on function app_private.get_institute_report_export(uuid,text,text,text,text,uuid,uuid,uuid,uuid,date,text) from public,anon,authenticated;
grant execute on function app_private.get_institute_report_export(uuid,text,text,text,text,uuid,uuid,uuid,uuid,date,text) to authenticated;
create function public.get_institute_report_export(target_institute_id uuid,report_kind text,range_kind text default 'MONTH',from_date text default null,to_date_exclusive text default null,target_class_id uuid default null,target_student_id uuid default null,target_session_id uuid default null,target_collector_membership_id uuid default null,fee_period_start date default null,method_filter text default null) returns jsonb language sql volatile security invoker set search_path='' as $$ select app_private.get_institute_report_export(target_institute_id,report_kind,range_kind,from_date,to_date_exclusive,target_class_id,target_student_id,target_session_id,target_collector_membership_id,fee_period_start,method_filter) $$;
revoke all on function public.get_institute_report_export(uuid,text,text,text,text,uuid,uuid,uuid,uuid,date,text) from public,anon,authenticated;
grant execute on function public.get_institute_report_export(uuid,text,text,text,text,uuid,uuid,uuid,uuid,date,text) to authenticated;
-- Dashboard uses existing operational permissions, independently gated sections.
create function app_private.get_institute_dashboard(target_institute_id uuid) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare u uuid:=auth.uid(); sid uuid; m uuid; tz text; d date; stamp timestamptz; lo timestamptz; hi timestamptz; finance jsonb; attendance jsonb; notifications jsonb; sessions jsonb;
begin
 if u is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' or not app_private.is_active_member(target_institute_id) then raise exception 'Not authorized' using errcode='42501'; end if;
 begin sid:=(auth.jwt()->>'session_id')::uuid; exception when invalid_text_representation then raise exception 'Not authorized' using errcode='42501'; end;
 select i.timezone into tz from public.institutes i where i.id=target_institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Not authorized' using errcode='42501'; end if;
 select x.id into m from public.institute_memberships x where x.institute_id=target_institute_id and x.user_id=u and x.status='ACTIVE' for update;
 if m is null or sid is null or not exists(select 1 from auth.sessions s where s.id=sid and s.user_id=u and (s.not_after is null or s.not_after>clock_timestamp()))
 or not exists(select 1 from auth.users a where a.id=u and a.email_confirmed_at is not null and not coalesce(a.is_anonymous,false) and (a.banned_until is null or a.banned_until<=clock_timestamp())) then raise exception 'Not authorized' using errcode='42501'; end if;
 stamp:=clock_timestamp(); d:=(stamp at time zone tz)::date; lo:=d::timestamp at time zone tz; hi:=(d+1)::timestamp at time zone tz;
 select jsonb_build_object('today_count',count(*),'completed_count',count(*) filter(where s.status='COMPLETED'),'items',coalesce((select jsonb_agg(to_jsonb(x) order by x.starts_at,x.id) from (select a.id,a.starts_at,a.ends_at,a.venue_name,a.status,c.name as class_name from public.sessions a join public.classes c on c.institute_id=a.institute_id and c.id=a.class_id where a.institute_id=target_institute_id and a.session_date=d and a.status in ('SCHEDULED','COMPLETED') order by a.starts_at,a.id limit 20) x),'[]'::jsonb)) into sessions from public.sessions s where s.institute_id=target_institute_id and s.session_date=d and s.status in ('SCHEDULED','COMPLETED');
 if app_private.has_permission(target_institute_id,'REPORT_VIEW') or app_private.has_permission(target_institute_id,'PAYMENT_RECORD') then
 select jsonb_build_object('today_collected_lkr',(select round(coalesce(sum(t.amount),0),2)::text from public.payment_transactions t where t.institute_id=target_institute_id and t.collected_at>=lo and t.collected_at<hi),'outstanding_lkr',round(coalesce(sum(o.amount-coalesce(a.amount,0)),0),2)::text,'outstanding_basis','ALL_GENERATED_OBLIGATIONS_CURRENT') into finance from public.fee_obligations o left join public.payment_allocations a on a.institute_id=o.institute_id and a.obligation_id=o.id where o.institute_id=target_institute_id;
 end if;
 if app_private.has_permission(target_institute_id,'REPORT_VIEW') or app_private.has_permission(target_institute_id,'ATTENDANCE_RECORD') then
 select jsonb_build_object('present_count',count(*) filter(where coalesce(k.to_status,a.status)='PRESENT'),'absent_count',count(*) filter(where coalesce(k.to_status,a.status)='ABSENT'),'incomplete_sessions',(select count(*) from public.sessions x where x.institute_id=target_institute_id and x.session_date=d and x.status in ('SCHEDULED','COMPLETED') and x.starts_at<=stamp and x.finalised_at is null)) into attendance
 from app_private.attendance_records a join public.sessions s on s.institute_id=a.institute_id and s.id=a.session_id left join lateral (select x.to_status from app_private.attendance_corrections x where x.institute_id=a.institute_id and x.attendance_id=a.id order by x.version desc limit 1) k on true where a.institute_id=target_institute_id and s.session_date=d and s.status in ('SCHEDULED','COMPLETED');
 end if;
 if app_private.has_permission(target_institute_id,'NOTIFICATION_MANAGE') then select jsonb_build_object('failed_count',count(*) filter(where delivery_status='FAILED'),'basis','CURRENT_ALL_HISTORY') into notifications from app_private.notification_delivery_state where institute_id=target_institute_id; end if;
 return jsonb_build_object('schema_version',1,'institute_id',target_institute_id,'timezone',tz,'local_date',d,'generated_at',stamp,'active_classes',(select count(*) from public.classes c where c.institute_id=target_institute_id and c.archived_at is null),'sessions',sessions,'finance',finance,'attendance',attendance,'notifications',notifications);
end $$;
revoke all on function app_private.get_institute_dashboard(uuid) from public,anon,authenticated;
grant execute on function app_private.get_institute_dashboard(uuid) to authenticated;
create function public.get_institute_dashboard(target_institute_id uuid) returns jsonb language sql volatile security invoker set search_path='' as $$ select app_private.get_institute_dashboard(target_institute_id) $$;
revoke all on function public.get_institute_dashboard(uuid) from public,anon,authenticated;
grant execute on function public.get_institute_dashboard(uuid) to authenticated;
