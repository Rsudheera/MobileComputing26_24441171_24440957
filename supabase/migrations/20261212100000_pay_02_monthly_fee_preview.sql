-- PAY-02.1: approved two-tier monthly fee calculation and non-binding preview.
-- Candidate; no obligations, collections or payment records are created.
create function app_private.monthly_fee_rate(total_days integer, eligible_days integer)
returns integer language plpgsql immutable security invoker set search_path='' as $$
begin
 if total_days is null or eligible_days is null or total_days not between 0 and 31
    or eligible_days not between 0 and total_days then
   raise exception 'Invalid eligible day counts' using errcode='22023';
 end if;
 return case when eligible_days=0 then 0 when eligible_days*2>total_days then 100 else 60 end;
end $$;
revoke all on function app_private.monthly_fee_rate(integer,integer) from public,anon,authenticated;

create function app_private.monthly_fee_preview(target_institute_id uuid,target_class_id uuid,target_student_id uuid,month_start text)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare
 period_start date; period_end date; first_day date; total_days integer; eligible_days integer;
 rate integer; fee public.class_fee_settings%rowtype; due_day integer; due_date date;
 total_amount numeric; actor uuid; schedule_days date[]; covered_days date[];
begin
 actor:=app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 if month_start is null or month_start !~ '^[0-9]{4}-[0-9]{2}-01$' then
   raise exception 'Expected YYYY-MM-01' using errcode='22023';
 end if;
 period_start:=month_start::date;
 if period_start < date '2000-01-01' or period_start >= date '2100-01-01' then
   raise exception 'Month outside supported range' using errcode='22023';
 end if;
 period_end:=(period_start+interval '1 month')::date;
 perform 1 from public.classes c where c.institute_id=target_institute_id and c.id=target_class_id;
 if not found then raise exception 'Class not found' using errcode='22023'; end if;
 perform 1 from public.students s where s.institute_id=target_institute_id and s.id=target_student_id;
 if not found then raise exception 'Student not found' using errcode='22023'; end if;
 -- Institute lock serializes supported class, session and enrolment operations.
 -- Count dates, not sessions, not actual check-ins. Union all effective enrolment periods.
 with days as (
   select distinct s.session_date as d from public.sessions s
   where s.institute_id=target_institute_id and s.class_id=target_class_id
     and s.session_date>=period_start and s.session_date<period_end
     and s.status in ('SCHEDULED','COMPLETED')
 ), coverage as (
   select d,exists(select 1 from public.enrolments e
     where e.institute_id=target_institute_id and e.class_id=target_class_id and e.student_id=target_student_id
       and e.start_date<=d and (e.end_date is null or e.end_date>d)) as eligible from days
 )
 select count(*)::integer,count(*) filter(where eligible)::integer,min(d) filter(where eligible),
   coalesce(array_agg(d order by d),array[]::date[]),
   coalesce(array_agg(d order by d) filter(where eligible),array[]::date[])
 into total_days,eligible_days,first_day,schedule_days,covered_days from coverage;
 rate:=app_private.monthly_fee_rate(total_days,eligible_days);
 if total_days=0 then
   return jsonb_build_object('status','NO_SCHEDULE','binding',false,'period_start',period_start,'period_end',period_end,
     'class_id',target_class_id,'student_id',target_student_id,'scheduled_days',0,'eligible_days',0,'rate_percent',null,'amount',null,
     'scheduled_dates',schedule_days,'eligible_dates',covered_days);
 end if;
 if eligible_days=0 then
   return jsonb_build_object('status','NO_ELIGIBLE_DAYS','binding',false,'period_start',period_start,'period_end',period_end,
     'class_id',target_class_id,'student_id',target_student_id,'scheduled_days',total_days,'eligible_days',0,'rate_percent',0,'amount',0,
     'currency','LKR','scheduled_dates',schedule_days,'eligible_dates',covered_days);
 end if;
 -- First eligible class day selects the provisional fee version. No fallback to a future version.
 select f.* into fee from public.class_fee_settings f
 where f.institute_id=target_institute_id and f.class_id=target_class_id
 and f.effective_from<=first_day and (f.effective_to is null or f.effective_to>first_day);
 if not found then raise exception 'No effective fee setting' using errcode='22023'; end if;
 if fee.fee_cycle<>'MONTHLY' then raise exception 'Unsupported fee cycle' using errcode='22023'; end if;
 if coalesce(fee.due_date_rule->>'day','') !~ '^([1-9]|[12][0-9]|3[01])$' then
   raise exception 'Invalid monthly due day' using errcode='22023';
 end if;
 due_day:=(fee.due_date_rule->>'day')::integer;
 due_date:=period_start+least(due_day-1,period_end-period_start-1);
 total_amount:=round(fee.amount*rate/100,2);
 return jsonb_build_object('status','PREVIEW','binding',false,'period_start',period_start,'period_end',period_end,
   'class_id',target_class_id,'student_id',target_student_id,'scheduled_days',total_days,'eligible_days',eligible_days,
   'scheduled_dates',schedule_days,'eligible_dates',covered_days,'rate_percent',rate,'fee_setting_id',fee.id,
   'fee_effective_on',first_day,'base_amount',fee.amount,'amount',total_amount,'currency','LKR','due_date',due_date);
end $$;
revoke all on function app_private.monthly_fee_preview(uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function app_private.monthly_fee_preview(uuid,uuid,uuid,text) to authenticated;
create function public.monthly_fee_preview(target_institute_id uuid,target_class_id uuid,target_student_id uuid,month_start text)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.monthly_fee_preview(target_institute_id,target_class_id,target_student_id,month_start)
$$;
revoke all on function public.monthly_fee_preview(uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.monthly_fee_preview(uuid,uuid,uuid,text) to authenticated;
