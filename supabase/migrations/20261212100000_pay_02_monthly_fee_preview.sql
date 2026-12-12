-- PAY-02.1: approved two-tier monthly fee calculation and non-binding preview.
-- Candidate; no obligations, collections or payment records are created.
-- Append-only policy versions; null class_id denotes institute default.
-- INHERIT is an explicit class reset; built-in defaults apply until an institute version exists.
create table public.monthly_fee_policies (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null references public.institutes(id) on delete restrict,
 class_id uuid,
 effective_from date not null check(extract(day from effective_from)=1 and effective_from>=date '2000-01-01' and effective_from<date '2100-01-01'),
 mode text not null check(mode in ('CUSTOM','INHERIT')),
 reduced_fee_enabled boolean,
 eligibility_threshold integer,
 reduced_fee_percent integer,
 created_by_membership_id uuid not null,
 created_at timestamptz not null default now(),
 unique(institute_id,id),
 foreign key(institute_id,class_id) references public.classes(institute_id,id) on delete restrict,
 foreign key(institute_id,created_by_membership_id) references public.institute_memberships(institute_id,id) on delete restrict,
 check((mode='INHERIT' and class_id is not null and reduced_fee_enabled is null and eligibility_threshold is null and reduced_fee_percent is null)
    or (mode='CUSTOM' and reduced_fee_enabled is not null and eligibility_threshold is not null and eligibility_threshold between 0 and 100 and reduced_fee_percent is not null and reduced_fee_percent between 0 and 100))
);
create unique index monthly_fee_policies_institute_version on public.monthly_fee_policies(institute_id,effective_from) where class_id is null;
create unique index monthly_fee_policies_class_version on public.monthly_fee_policies(institute_id,class_id,effective_from) where class_id is not null;
alter table public.monthly_fee_policies enable row level security;
revoke all on public.monthly_fee_policies from public,anon,authenticated;
grant select on public.monthly_fee_policies to authenticated;
create policy owner_read_fee_policies on public.monthly_fee_policies for select to authenticated using(app_private.is_owner_admin(institute_id));

create function app_private.resolve_monthly_fee_policy(target_institute_id uuid,target_class_id uuid,period_start date)
returns jsonb language plpgsql stable security invoker set search_path='' as $
declare p public.monthly_fee_policies%rowtype;
begin
 if target_class_id is not null then
   select x.* into p from public.monthly_fee_policies x where x.institute_id=target_institute_id and x.class_id=target_class_id and x.effective_from<=period_start order by x.effective_from desc limit 1;
   if found and p.mode='CUSTOM' then
     return jsonb_build_object('source','CLASS','policy_id',p.id,'effective_from',p.effective_from,'reduced_fee_enabled',p.reduced_fee_enabled,'eligibility_threshold',p.eligibility_threshold,'reduced_fee_percent',p.reduced_fee_percent);
   end if;
 end if;
 select x.* into p from public.monthly_fee_policies x where x.institute_id=target_institute_id and x.class_id is null and x.effective_from<=period_start order by x.effective_from desc limit 1;
 if found then
   return jsonb_build_object('source','INSTITUTE','policy_id',p.id,'effective_from',p.effective_from,'reduced_fee_enabled',p.reduced_fee_enabled,'eligibility_threshold',p.eligibility_threshold,'reduced_fee_percent',p.reduced_fee_percent);
 end if;
 return jsonb_build_object('source','SYSTEM_DEFAULT','policy_id',null,'effective_from',null,'reduced_fee_enabled',true,'eligibility_threshold',50,'reduced_fee_percent',60);
end $;
revoke all on function app_private.resolve_monthly_fee_policy(uuid,uuid,date) from public,anon,authenticated;

-- Owner-only append. New versions become effective on a billing-month boundary.
create function app_private.set_monthly_fee_policy(target_institute_id uuid,target_class_id uuid,effective_month text,policy_mode text,reduced_enabled boolean,threshold_percent integer,reduced_percent integer)
returns jsonb language plpgsql volatile security definer set search_path='' as $
declare actor uuid; d date; local_today date; old_policy jsonb; new_policy public.monthly_fee_policies%rowtype; latest date;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 if not app_private.is_owner_admin(target_institute_id) then raise exception 'Owner authorization required' using errcode='42501'; end if;
 if effective_month is null or effective_month !~ '^[0-9]{4}-[0-9]{2}-01
returns integer language plpgsql immutable security invoker set search_path='' as $$
begin
 if total_days is null or eligible_days is null or total_days not between 0 and 31
    or eligible_days not between 0 and total_days or reduced_enabled is null
    or threshold_percent is null or threshold_percent not between 0 and 100 or reduced_percent is null or reduced_percent not between 0 and 100 then
   raise exception 'Invalid eligible day counts' using errcode='22023';
 end if;
 return case when eligible_days=0 then 0 when not reduced_enabled or eligible_days*100>total_days*threshold_percent then 100 else reduced_percent end;
end $$;
revoke all on function app_private.monthly_fee_rate(integer,integer,boolean,integer,integer) from public,anon,authenticated;

create function app_private.monthly_fee_preview(target_institute_id uuid,target_class_id uuid,target_student_id uuid,month_start text)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare
 period_start date; period_end date; first_day date; total_days integer; eligible_days integer;
 rate integer; policy jsonb; fee public.class_fee_settings%rowtype; due_day integer; due_date date;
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
 policy:=app_private.resolve_monthly_fee_policy(target_institute_id,target_class_id,period_start);
 rate:=app_private.monthly_fee_rate(total_days,eligible_days,(policy->>'reduced_fee_enabled')::boolean,(policy->>'eligibility_threshold')::integer,(policy->>'reduced_fee_percent')::integer);
 if total_days=0 then
   return jsonb_build_object('status','NO_SCHEDULE','binding',false,'policy',policy,'period_start',period_start,'period_end',period_end,
     'class_id',target_class_id,'student_id',target_student_id,'scheduled_days',0,'eligible_days',0,'rate_percent',null,'amount',null,
     'scheduled_dates',schedule_days,'eligible_dates',covered_days);
 end if;
 if eligible_days=0 then
   return jsonb_build_object('status','NO_ELIGIBLE_DAYS','binding',false,'policy',policy,'period_start',period_start,'period_end',period_end,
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
 return jsonb_build_object('status','PREVIEW','binding',false,'policy',policy,'period_start',period_start,'period_end',period_end,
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
 then raise exception 'Expected YYYY-MM-01' using errcode='22023'; end if;
 d:=effective_month::date;
 select (now() at time zone i.timezone)::date into local_today from public.institutes i where i.id=target_institute_id;
 if d<local_today or d<date '2000-01-01' or d>=date '2100-01-01' then raise exception 'Policy must start on a current or future month boundary' using errcode='22023'; end if;
 if target_class_id is not null then
   perform 1 from public.classes c where c.institute_id=target_institute_id and c.id=target_class_id and c.archived_at is null;
   if not found then raise exception 'Active class not found' using errcode='22023'; end if;
 end if;
 if policy_mode is null or policy_mode not in ('CUSTOM','INHERIT')
    or (policy_mode='INHERIT' and (target_class_id is null or reduced_enabled is not null or threshold_percent is not null or reduced_percent is not null))
    or (policy_mode='CUSTOM' and (reduced_enabled is null or threshold_percent is null or threshold_percent not between 0 and 100 or reduced_percent is null or reduced_percent not between 0 and 100)) then
   raise exception 'Invalid fee policy' using errcode='22023';
 end if;
 select max(x.effective_from) into latest from public.monthly_fee_policies x where x.institute_id=target_institute_id and x.class_id is not distinct from target_class_id;
 if latest is not null and d<=latest then raise exception 'Policy versions must be appended chronologically' using errcode='22023'; end if;
 old_policy:=app_private.resolve_monthly_fee_policy(target_institute_id,target_class_id,d);
 insert into public.monthly_fee_policies(institute_id,class_id,effective_from,mode,reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,created_by_membership_id)
 values(target_institute_id,target_class_id,d,policy_mode,reduced_enabled,threshold_percent,reduced_percent,actor) returning * into new_policy;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'SET_MONTHLY_FEE_POLICY','monthly_fee_policies',new_policy.id,old_policy,to_jsonb(new_policy));
 return jsonb_build_object('id',new_policy.id,'effective_from',d,'mode',policy_mode,'policy',app_private.resolve_monthly_fee_policy(target_institute_id,target_class_id,d));
end $;
revoke all on function app_private.set_monthly_fee_policy(uuid,uuid,text,text,boolean,integer,integer) from public,anon,authenticated;
grant execute on function app_private.set_monthly_fee_policy(uuid,uuid,text,text,boolean,integer,integer) to authenticated;
create function public.set_monthly_fee_policy(target_institute_id uuid,target_class_id uuid,effective_month text,policy_mode text,reduced_enabled boolean,threshold_percent integer,reduced_percent integer)
returns jsonb language sql volatile security invoker set search_path='' as $
 select app_private.set_monthly_fee_policy(target_institute_id,target_class_id,effective_month,policy_mode,reduced_enabled,threshold_percent,reduced_percent)
$;
revoke all on function public.set_monthly_fee_policy(uuid,uuid,text,text,boolean,integer,integer) from public,anon,authenticated;
grant execute on function public.set_monthly_fee_policy(uuid,uuid,text,text,boolean,integer,integer) to authenticated;

-- Resolve the policy for the selected month, even when no students or sessions exist.
create function app_private.get_monthly_fee_policy(target_institute_id uuid,target_class_id uuid,month_start text)
returns jsonb language plpgsql volatile security definer set search_path='' as $
declare d date;
begin
 perform app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 if month_start is null or month_start !~ '^[0-9]{4}-[0-9]{2}-01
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
   return jsonb_build_object('status','NO_SCHEDULE','binding',false,'policy',policy,'period_start',period_start,'period_end',period_end,
     'class_id',target_class_id,'student_id',target_student_id,'scheduled_days',0,'eligible_days',0,'rate_percent',null,'amount',null,
     'scheduled_dates',schedule_days,'eligible_dates',covered_days);
 end if;
 if eligible_days=0 then
   return jsonb_build_object('status','NO_ELIGIBLE_DAYS','binding',false,'policy',policy,'period_start',period_start,'period_end',period_end,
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
 return jsonb_build_object('status','PREVIEW','binding',false,'policy',policy,'period_start',period_start,'period_end',period_end,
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
 then raise exception 'Expected YYYY-MM-01' using errcode='22023'; end if;
 d:=month_start::date;
 if d<date '2000-01-01' or d>=date '2100-01-01' then raise exception 'Month outside supported range' using errcode='22023'; end if;
 if target_class_id is not null and not exists(select 1 from public.classes c where c.institute_id=target_institute_id and c.id=target_class_id) then raise exception 'Class not found' using errcode='22023'; end if;
 return app_private.resolve_monthly_fee_policy(target_institute_id,target_class_id,d);
end $;
revoke all on function app_private.get_monthly_fee_policy(uuid,uuid,text) from public,anon,authenticated;
grant execute on function app_private.get_monthly_fee_policy(uuid,uuid,text) to authenticated;
create function public.get_monthly_fee_policy(target_institute_id uuid,target_class_id uuid,month_start text)
returns jsonb language sql volatile security invoker set search_path='' as $
 select app_private.get_monthly_fee_policy(target_institute_id,target_class_id,month_start)
$;
revoke all on function public.get_monthly_fee_policy(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.get_monthly_fee_policy(uuid,uuid,text) to authenticated;

create function app_private.monthly_fee_rate(total_days integer, eligible_days integer, reduced_enabled boolean, threshold_percent integer, reduced_percent integer)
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
   return jsonb_build_object('status','NO_SCHEDULE','binding',false,'policy',policy,'period_start',period_start,'period_end',period_end,
     'class_id',target_class_id,'student_id',target_student_id,'scheduled_days',0,'eligible_days',0,'rate_percent',null,'amount',null,
     'scheduled_dates',schedule_days,'eligible_dates',covered_days);
 end if;
 if eligible_days=0 then
   return jsonb_build_object('status','NO_ELIGIBLE_DAYS','binding',false,'policy',policy,'period_start',period_start,'period_end',period_end,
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
 return jsonb_build_object('status','PREVIEW','binding',false,'policy',policy,'period_start',period_start,'period_end',period_end,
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
