-- PAY-03.5 candidate: current settlement projection from immutable allocations.
-- A positive obligation is paid only if its unique full allocation exists.
-- The public invoker wrapper, argument list, access check and pagination remain unchanged.
create or replace function app_private.list_fee_obligations(target_institute_id uuid,from_month text,to_month_exclusive text,target_student_id uuid default null,target_class_id uuid default null,fee_filter text default 'ALL',after_due_date date default null,after_id uuid default null,page_size integer default 50)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare d1 date; d2 date; local_today date; result jsonb;
begin
 perform app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 if from_month is null or from_month !~ '^[0-9]{4}-[0-9]{2}-01$' or to_month_exclusive is null or to_month_exclusive !~ '^[0-9]{4}-[0-9]{2}-01$' then
   raise exception 'Expected YYYY-MM-01 month boundaries' using errcode='22023';
 end if;
 d1:=from_month::date; d2:=to_month_exclusive::date;
 if d1<date '2000-01-01' or d2>date '2100-01-01' or d2<=d1 or d2>(d1+interval '12 months')::date then raise exception 'Invalid billing range (maximum 12 months)' using errcode='22023'; end if;
 if fee_filter is null or fee_filter not in ('ALL','OUTSTANDING','UNPAID','PAID','OVERDUE','DUE_TODAY','UPCOMING','ZERO_FEE')
 or page_size is null or page_size not between 1 and 100 or (after_due_date is null)<>(after_id is null)
 or (after_due_date is not null and (after_due_date<d1 or after_due_date>=d2)) then
   raise exception 'Invalid filter, page size or cursor' using errcode='22023';
 end if;
 if target_student_id is not null and not exists(select 1 from public.students s where s.institute_id=target_institute_id and s.id=target_student_id) then raise exception 'Student not found' using errcode='22023'; end if;
 if target_class_id is not null and not exists(select 1 from public.classes c where c.institute_id=target_institute_id and c.id=target_class_id) then raise exception 'Class not found' using errcode='22023'; end if;
 select (now() at time zone i.timezone)::date into local_today from public.institutes i where i.id=target_institute_id;
 with projected as (
   select o.id,o.student_id,s.student_code,s.full_name as student_name,o.class_id,c.class_code,c.name as class_name,
     o.period_start,o.period_end,o.due_date,o.amount,o.currency,o.base_amount,o.rate_percent,o.scheduled_days,o.eligible_days,
     o.policy_id,o.policy_source,o.fee_setting_id,o.created_at,
     coalesce(a.amount,0) as paid_amount,
     o.amount-coalesce(a.amount,0) as outstanding_amount,
     case when o.amount=0 then 'ZERO_FEE' when a.id is not null then 'PAID' else 'UNPAID' end as settlement_status,
     a.transaction_id as payment_transaction_id,t.collected_at as paid_at,
     case when o.amount=0 then 'ZERO_FEE' when a.id is not null then 'PAID' when o.due_date<local_today then 'OVERDUE' when o.due_date=local_today then 'DUE_TODAY' else 'UPCOMING' end as due_status
   from public.fee_obligations o
   join public.students s on s.institute_id=o.institute_id and s.id=o.student_id
   join public.classes c on c.institute_id=o.institute_id and c.id=o.class_id
   left join public.payment_allocations a on a.institute_id=o.institute_id and a.student_id=o.student_id and a.obligation_id=o.id
   left join public.payment_transactions t on t.institute_id=a.institute_id and t.student_id=a.student_id and t.id=a.transaction_id
   where o.institute_id=target_institute_id and o.period_start>=d1 and o.period_start<d2
     and (target_student_id is null or o.student_id=target_student_id)
     and (target_class_id is null or o.class_id=target_class_id)
 ), matched as materialized (
   select * from projected p where fee_filter='ALL' or (fee_filter in ('OUTSTANDING','UNPAID') and p.settlement_status='UNPAID') or p.due_status=fee_filter
 ), windowed as (
   select * from matched x where after_due_date is null or (x.due_date,x.id)>(after_due_date,after_id)
   order by x.due_date,x.id limit (page_size+1)
 ), page as (
   select * from windowed order by due_date,id limit page_size
 ), totals as (
   select count(*) as obligation_count, count(*) filter(where settlement_status='UNPAID') as outstanding_count,
     count(*) filter(where settlement_status='PAID') as paid_count,
     count(*) filter(where due_status='OVERDUE') as overdue_count,
     count(*) filter(where due_status='DUE_TODAY') as due_today_count,
     count(*) filter(where due_status='UPCOMING') as upcoming_count,
     count(*) filter(where due_status='ZERO_FEE') as zero_fee_count,
     coalesce(sum(amount),0) as generated_total,
     coalesce(sum(paid_amount),0) as paid_total,
     coalesce(sum(outstanding_amount),0) as outstanding_total,
     coalesce(sum(outstanding_amount) filter(where due_status='OVERDUE'),0) as overdue_total,
     coalesce(sum(outstanding_amount) filter(where due_status='DUE_TODAY'),0) as due_today_total,
     coalesce(sum(outstanding_amount) filter(where due_status='UPCOMING'),0) as upcoming_total
   from matched
 )
 select jsonb_build_object('as_of_date',local_today,'from_month',d1,'to_month_exclusive',d2,
   'currency','LKR','balance_basis','PAYMENT_ALLOCATIONS','payments_supported',true,'filter',fee_filter,
   'summary',(select to_jsonb(t) from totals t),
   'items',coalesce((select jsonb_agg(to_jsonb(p) order by p.due_date,p.id) from page p),'[]'::jsonb),
   'has_more',(select count(*)>page_size from windowed),
   'next_cursor',case when (select count(*)>page_size from windowed) then
      (select jsonb_build_object('after_due_date',p.due_date,'after_id',p.id) from page p order by p.due_date desc,p.id desc limit 1) else null end)
 into result;
 return result;
end $$;
revoke all on function app_private.list_fee_obligations(uuid,text,text,uuid,uuid,text,date,uuid,integer) from public,anon,authenticated;
grant execute on function app_private.list_fee_obligations(uuid,text,text,uuid,uuid,text,date,uuid,integer) to authenticated;
