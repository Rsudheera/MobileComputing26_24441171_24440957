-- PAY-03.6 candidate: read-only payment history and itemized receipt references.
-- Dates are institute-local collection dates, not billing months.
create function app_private.list_payment_transactions(target_institute_id uuid,from_date text,to_date_exclusive text,target_student_id uuid default null,target_collector_membership_id uuid default null,after_collected_at timestamptz default null,after_id uuid default null,page_size integer default 50)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare d1 date; d2 date; tz text; lo timestamptz; hi timestamptz; result jsonb;
begin
 perform app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 if from_date is null or from_date !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or to_date_exclusive is null or to_date_exclusive !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
   raise exception 'Expected YYYY-MM-DD collection date boundaries' using errcode='22023';
 end if;
 d1:=from_date::date; d2:=to_date_exclusive::date;
 if d1<date '2000-01-01' or d2>date '2100-01-01' or d2<=d1 or d2-d1>366 then
   raise exception 'Invalid collection date range (maximum 366 days)' using errcode='22023';
 end if;
 select i.timezone into tz from public.institutes i where i.id=target_institute_id;
 lo:=d1::timestamp at time zone tz; hi:=d2::timestamp at time zone tz;
 if page_size is null or page_size not between 1 and 100 or (after_collected_at is null)<>(after_id is null)
 or (after_collected_at is not null and (not isfinite(after_collected_at) or after_collected_at<lo or after_collected_at>=hi)) then
   raise exception 'Invalid page size or cursor' using errcode='22023';
 end if;
 if target_student_id is not null and not exists(select 1 from public.students s where s.institute_id=target_institute_id and s.id=target_student_id) then
   raise exception 'Student not found' using errcode='22023';
 end if;
 if target_collector_membership_id is not null and not exists(select 1 from public.institute_memberships m where m.institute_id=target_institute_id and m.id=target_collector_membership_id) then
   raise exception 'Collector not found' using errcode='22023';
 end if;
 with matched as materialized (
   select t.id,t.student_id,s.student_code,s.full_name as student_name,t.collected_by_membership_id,t.receipt_number,t.amount,t.currency,t.method,t.external_reference,t.collected_at,t.recorded_at
   from public.payment_transactions t
   join public.students s on s.institute_id=t.institute_id and s.id=t.student_id
   where t.institute_id=target_institute_id and t.collected_at>=lo and t.collected_at<hi
     and (target_student_id is null or t.student_id=target_student_id)
     and (target_collector_membership_id is null or t.collected_by_membership_id=target_collector_membership_id)
 ), windowed as (
   select * from matched m where after_collected_at is null or m.collected_at<after_collected_at or (m.collected_at=after_collected_at and m.id>after_id)
   order by m.collected_at desc,m.id asc limit (page_size+1)
 ), page as (
   select * from windowed order by collected_at desc,id asc limit page_size
 ), totals as (
   select count(*) as transaction_count,coalesce(sum(amount),0) as collected_total from matched
 )
 select jsonb_build_object('from_date',d1,'to_date_exclusive',d2,'timezone',tz,'currency','LKR',
   'summary',(select to_jsonb(t) from totals t),
   'items',coalesce((select jsonb_agg(to_jsonb(p)||jsonb_build_object('allocation_count',(select count(*) from public.payment_allocations a where a.institute_id=target_institute_id and a.student_id=p.student_id and a.transaction_id=p.id)) order by p.collected_at desc,p.id asc) from page p),'[]'::jsonb),
   'has_more',(select count(*)>page_size from windowed),
   'next_cursor',case when (select count(*)>page_size from windowed) then
      (select jsonb_build_object('after_collected_at',p.collected_at,'after_id',p.id) from page p order by p.collected_at asc,p.id desc limit 1) else null end)
 into result;
 return result;
end $$;
revoke all on function app_private.list_payment_transactions(uuid,text,text,uuid,uuid,timestamptz,uuid,integer) from public,anon,authenticated;
grant execute on function app_private.list_payment_transactions(uuid,text,text,uuid,uuid,timestamptz,uuid,integer) to authenticated;
create function public.list_payment_transactions(target_institute_id uuid,from_date text,to_date_exclusive text,target_student_id uuid default null,target_collector_membership_id uuid default null,after_collected_at timestamptz default null,after_id uuid default null,page_size integer default 50)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.list_payment_transactions(target_institute_id,from_date,to_date_exclusive,target_student_id,target_collector_membership_id,after_collected_at,after_id,page_size)
$$;
revoke all on function public.list_payment_transactions(uuid,text,text,uuid,uuid,timestamptz,uuid,integer) from public,anon,authenticated;
grant execute on function public.list_payment_transactions(uuid,text,text,uuid,uuid,timestamptz,uuid,integer) to authenticated;

create function app_private.get_payment_details(target_institute_id uuid,target_transaction_id uuid default null,target_receipt_number text default null)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare tx public.payment_transactions%rowtype; receipt text; student jsonb; items jsonb; tz text;
begin
 perform app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 if (target_transaction_id is null)=(target_receipt_number is null) then
   raise exception 'Specify exactly one transaction ID or receipt number' using errcode='22023';
 end if;
 if target_receipt_number is not null then
   if length(target_receipt_number)>80 then raise exception 'Invalid receipt number' using errcode='22023'; end if;
   receipt:=upper(btrim(target_receipt_number));
   if receipt !~ '^RCPT-[0-9A-F]{32}$' then raise exception 'Invalid receipt number' using errcode='22023'; end if;
 end if;
 select t.* into tx from public.payment_transactions t where t.institute_id=target_institute_id
 and ((target_transaction_id is not null and t.id=target_transaction_id) or (receipt is not null and t.receipt_number=receipt));
 if not found then raise exception 'Payment not found' using errcode='22023',detail='PAYMENT_NOT_FOUND'; end if;
 select i.timezone into tz from public.institutes i where i.id=target_institute_id;
 select jsonb_build_object('id',s.id,'student_code',s.student_code,'student_name',s.full_name,'active',s.active)
 into student from public.students s where s.institute_id=target_institute_id and s.id=tx.student_id;
 select coalesce(jsonb_agg(jsonb_build_object('allocation_id',a.id,'obligation_id',o.id,'class_id',o.class_id,
 'class_code',c.class_code,'class_name',c.name,'period_start',o.period_start,'period_end',o.period_end,'due_date',o.due_date,
 'amount',a.amount,'currency',o.currency) order by o.period_start,o.class_id,o.id),'[]'::jsonb)
 into items from public.payment_allocations a
 join public.fee_obligations o on o.institute_id=a.institute_id and o.student_id=a.student_id and o.id=a.obligation_id
 join public.classes c on c.institute_id=o.institute_id and c.id=o.class_id
 where a.institute_id=target_institute_id and a.student_id=tx.student_id and a.transaction_id=tx.id;
 return jsonb_build_object('transaction',to_jsonb(tx)-'idempotency_key','student',student,'allocations',items,'timezone',tz);
end $$;
revoke all on function app_private.get_payment_details(uuid,uuid,text) from public,anon,authenticated;
grant execute on function app_private.get_payment_details(uuid,uuid,text) to authenticated;
create function public.get_payment_details(target_institute_id uuid,target_transaction_id uuid default null,target_receipt_number text default null)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.get_payment_details(target_institute_id,target_transaction_id,target_receipt_number)
$$;
revoke all on function public.get_payment_details(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.get_payment_details(uuid,uuid,text) to authenticated;
