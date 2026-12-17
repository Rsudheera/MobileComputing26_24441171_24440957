-- PAY-06: proposed monthly billing policy and bounded owner-confirmed batch.
-- Existing obligations immutable; first issued obligation pins the class/month fee.
create function app_private.billing_month_fee_id(i uuid,c uuid,m date,first_scheduled date)
returns uuid language plpgsql stable security invoker set search_path='' as $$
declare f uuid; n bigint;
begin
 select count(distinct o.fee_setting_id),min(o.fee_setting_id::text)::uuid into n,f
 from public.fee_obligations o where o.institute_id=i and o.class_id=c and o.period_start=m;
 if n>1 then raise exception 'Conflicting historical fee versions; support review required' using errcode='22023',detail='FEE_VERSION_CONFLICT'; end if;
 if n=1 then return f; end if;
 select x.id into f from public.class_fee_settings x where x.institute_id=i and x.class_id=c
 and x.effective_from<=first_scheduled and (x.effective_to is null or x.effective_to>first_scheduled)
 order by x.effective_from desc limit 1;
 if f is null then raise exception 'No fee setting at first scheduled class day' using errcode='22023',detail='FEE_SETTING_MISSING'; end if;
 return f;
end $$;
revoke all on function app_private.billing_month_fee_id(uuid,uuid,date,date) from public,anon,authenticated;

create or replace function app_private.monthly_fee_preview(target_institute_id uuid,target_class_id uuid,target_student_id uuid,month_start text)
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
 -- One class-wide version, pinned by any existing obligation.
 select f.* into fee from public.class_fee_settings f
 where f.institute_id=target_institute_id and f.class_id=target_class_id
 and f.id=app_private.billing_month_fee_id(target_institute_id,target_class_id,period_start,schedule_days[1]);
 if not found then raise exception 'No effective fee setting' using errcode='22023'; end if;
 if fee.fee_cycle<>'MONTHLY' then raise exception 'Unsupported fee cycle' using errcode='22023'; end if;
 if coalesce(fee.due_date_rule->>'day','') !~ '^([1-9]|[12][0-9]|3[01])$' then
   raise exception 'Invalid monthly due day' using errcode='22023';
 end if;
 due_day:=(fee.due_date_rule->>'day')::integer;
 due_date:=greatest(period_start+least(due_day-1,period_end-period_start-1),first_day);
 total_amount:=round(fee.amount*rate/100,2);
 return jsonb_build_object('status','PREVIEW','binding',false,'policy',policy,'period_start',period_start,'period_end',period_end,
   'class_id',target_class_id,'student_id',target_student_id,'scheduled_days',total_days,'eligible_days',eligible_days,
   'scheduled_dates',schedule_days,'eligible_dates',covered_days,'rate_percent',rate,'fee_setting_id',fee.id,
   'fee_effective_on',fee.effective_from,'base_amount',fee.amount,'amount',total_amount,'currency','LKR','due_date',due_date);
end $$;

create or replace function app_private.guard_fee_obligation_insert() returns trigger language plpgsql security invoker set search_path='' as $$
declare p public.monthly_fee_policies%rowtype; f public.class_fee_settings%rowtype; expected_due integer;
begin
 perform 1 from public.institutes i where i.id=new.institute_id for update;
 if not found then raise exception 'Invalid obligation institute' using errcode='23503'; end if;
 if array_ndims(new.scheduled_dates) is distinct from 1 or array_ndims(new.eligible_dates) is distinct from 1
 or array_lower(new.scheduled_dates,1) is distinct from 1 or array_lower(new.eligible_dates,1) is distinct from 1
 or exists(select 1 from unnest(new.scheduled_dates||new.eligible_dates) as x(d) where d is null or d<new.period_start or d>=new.period_end)
 or new.scheduled_dates is distinct from array(select distinct d from unnest(new.scheduled_dates) as x(d) order by d)
 or new.eligible_dates is distinct from array(select distinct d from unnest(new.eligible_dates) as x(d) order by d) then
   raise exception 'Invalid obligation date evidence' using errcode='22023';
 end if;
 select x.* into f from public.class_fee_settings x where x.institute_id=new.institute_id and x.class_id=new.class_id and x.id=new.fee_setting_id;
 if not found or f.fee_cycle<>'MONTHLY' or f.amount<>new.base_amount or f.id is distinct from app_private.billing_month_fee_id(new.institute_id,new.class_id,new.period_start,new.scheduled_dates[1]) then
   raise exception 'Invalid fee setting snapshot' using errcode='22023';
 end if;
 if coalesce(f.due_date_rule->>'day','') !~ '^([1-9]|[12][0-9]|3[01])$' then raise exception 'Invalid due day' using errcode='22023'; end if;
 expected_due:=(f.due_date_rule->>'day')::integer;
 if new.due_date<>greatest(new.period_start+least(expected_due-1,new.period_end-new.period_start-1),new.eligible_dates[1]) then raise exception 'Invalid due date snapshot' using errcode='22023'; end if;
 if new.policy_id is not null then
   select x.* into p from public.monthly_fee_policies x where x.institute_id=new.institute_id and x.id=new.policy_id;
   if not found or p.mode<>'CUSTOM' or p.effective_from>new.period_start
     or (new.policy_source='CLASS' and p.class_id is distinct from new.class_id)
     or (new.policy_source='INSTITUTE' and p.class_id is not null)
     or p.reduced_fee_enabled is distinct from new.reduced_fee_enabled
     or p.eligibility_threshold is distinct from new.eligibility_threshold
     or p.reduced_fee_percent is distinct from new.reduced_fee_percent then
       raise exception 'Invalid fee policy snapshot' using errcode='22023';
   end if;
 end if;
 return new;
end $$;

-- PAY-02.3 candidate. Explicit owner-confirmed generation of one current-month obligation.
-- No scheduler, collection, adjustments, or client-controlled financial values.
create or replace function app_private.generate_monthly_fee_obligation(target_institute_id uuid,target_class_id uuid,target_student_id uuid,month_start text,confirmed_preview jsonb,schedule_confirmed boolean)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare
 actor uuid; m date; local_today date; quote jsonb; pol jsonb;
 existing public.fee_obligations%rowtype; created public.fee_obligations%rowtype;
 f public.class_fee_settings%rowtype; all_days date[]; covered_days date[];
begin
 actor:=app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 if not app_private.is_owner_admin(target_institute_id) then raise exception 'Owner authorization required for generation' using errcode='42501'; end if;
 if month_start is null or month_start !~ '^[0-9]{4}-[0-9]{2}-01$' then raise exception 'Expected YYYY-MM-01' using errcode='22023'; end if;
 m:=month_start::date;
 if m<date '2000-01-01' or m>=date '2100-01-01' then raise exception 'Month outside supported range' using errcode='22023'; end if;
 -- Check tenant identifiers even for replay. Existing rows are immutable and return unchanged.
 perform 1 from public.classes c where c.institute_id=target_institute_id and c.id=target_class_id;
 if not found then raise exception 'Class not found' using errcode='22023'; end if;
 perform 1 from public.students s where s.institute_id=target_institute_id and s.id=target_student_id;
 if not found then raise exception 'Student not found' using errcode='22023'; end if;
 select o.* into existing from public.fee_obligations o
 where o.institute_id=target_institute_id and o.class_id=target_class_id and o.student_id=target_student_id and o.period_start=m;
 if found then return jsonb_build_object('status','EXISTING','obligation',to_jsonb(existing)); end if;
 select (now() at time zone i.timezone)::date into local_today from public.institutes i where i.id=target_institute_id;
 if m<>date_trunc('month',local_today::timestamp)::date then raise exception 'New obligations limited to current billing month' using errcode='22023',detail='BILLING_MONTH_NOT_CURRENT'; end if;
 if schedule_confirmed is distinct from true then raise exception 'Confirm complete monthly class calendar' using errcode='22023',detail='SCHEDULE_CONFIRMATION_REQUIRED'; end if;
 if confirmed_preview is null or jsonb_typeof(confirmed_preview)<>'object' or octet_length(confirmed_preview::text)>16000 then raise exception 'Valid confirmed preview required' using errcode='22023'; end if;
 -- Recompute under the same tenant lock. Never insert client amounts, rates, IDs or dates.
 quote:=app_private.monthly_fee_preview(target_institute_id,target_class_id,target_student_id,month_start);
 if quote is distinct from confirmed_preview then raise exception 'Fee preview changed; refresh and reconfirm' using errcode='22023',detail='FEE_PREVIEW_CHANGED'; end if;
 if quote->>'status'='NO_SCHEDULE' then raise exception 'No scheduled class days' using errcode='22023',detail='NO_SCHEDULE'; end if;
 if quote->>'status'='NO_ELIGIBLE_DAYS' then return jsonb_build_object('status','NO_ELIGIBLE_DAYS','obligation',null); end if;
 if quote->>'status'<>'PREVIEW' then raise exception 'Unexpected fee preview' using errcode='22023'; end if;
 select array_agg(v::date order by v::date) into all_days from jsonb_array_elements_text(quote->'scheduled_dates') as x(v);
 select array_agg(v::date order by v::date) into covered_days from jsonb_array_elements_text(quote->'eligible_dates') as x(v);
 select x.* into f from public.class_fee_settings x where x.institute_id=target_institute_id and x.class_id=target_class_id and x.id=(quote->>'fee_setting_id')::uuid;
 if not found or f.id is distinct from app_private.billing_month_fee_id(target_institute_id,target_class_id,m,all_days[1]) then
   raise exception 'Invalid class billing-month fee version' using errcode='22023',detail='FEE_VERSION_CONFLICT';
 end if;
 pol:=quote->'policy';
 insert into public.fee_obligations(institute_id,class_id,student_id,period_start,period_end,fee_setting_id,policy_id,policy_source,
  reduced_fee_enabled,eligibility_threshold,reduced_fee_percent,scheduled_dates,eligible_dates,scheduled_days,eligible_days,
  rate_percent,base_amount,amount,currency,due_date,created_by_membership_id)
 values(target_institute_id,target_class_id,target_student_id,m,(quote->>'period_end')::date,f.id,(pol->>'policy_id')::uuid,pol->>'source',
  (pol->>'reduced_fee_enabled')::boolean,(pol->>'eligibility_threshold')::integer,(pol->>'reduced_fee_percent')::integer,
  all_days,covered_days,(quote->>'scheduled_days')::integer,(quote->>'eligible_days')::integer,
  (quote->>'rate_percent')::integer,(quote->>'base_amount')::numeric,(quote->>'amount')::numeric,'LKR',(quote->>'due_date')::date,actor)
 returning * into created;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'GENERATE_MONTHLY_FEE_OBLIGATION','fee_obligations',created.id,null,
 jsonb_build_object('obligation',to_jsonb(created),'schedule_confirmed',true,'calculation_version','MONTHLY_V2'));
 return jsonb_build_object('status','CREATED','obligation',to_jsonb(created));
end $$;

-- Owner-only bounded class batch. No scheduled issuance, payments or cards.
create function app_private.preview_monthly_fee_batch(target_institute_id uuid,target_class_ids uuid[],month_start text)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare m date; pend date; local_today date; cids uuid[]; n integer; rr record; q jsonb; o public.fee_obligations%rowtype; entries jsonb:='[]'; ready integer:=0; existing integer:=0; skipped integer:=0; blocked integer:=0; total numeric:=0; reason text;
begin
 perform app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 if not app_private.is_owner_admin(target_institute_id) then raise exception 'Owner authorization required' using errcode='42501'; end if;
 if month_start is null or month_start !~ '^[0-9]{4}-[0-9]{2}-01$' then raise exception 'Expected YYYY-MM-01' using errcode='22023'; end if;
 m:=month_start::date;
 select (now() at time zone i.timezone)::date into local_today from public.institutes i where i.id=target_institute_id;
 if m<>date_trunc('month',local_today::timestamp)::date or m<date '2000-01-01' or m>=date '2100-01-01' then raise exception 'Batch restricted to current month' using errcode='22023',detail='BILLING_MONTH_NOT_CURRENT'; end if;
 pend:=(m+interval '1 month')::date;
 if target_class_ids is null or coalesce(array_ndims(target_class_ids),0)<>1 or cardinality(target_class_ids) not between 1 and 20 or array_position(target_class_ids,null::uuid) is not null then raise exception 'Select 1–20 classes' using errcode='22023'; end if;
 select array_agg(distinct x order by x) into cids from unnest(target_class_ids) x;
 if cardinality(cids)<>cardinality(target_class_ids) then raise exception 'Duplicate class selection' using errcode='22023'; end if;
 if (select count(*) from public.classes c where c.institute_id=target_institute_id and c.id=any(cids) and c.archived_at is null)<>cardinality(cids) then raise exception 'Active class not found' using errcode='22023'; end if;
 select count(*) into n from (
 select e.class_id,e.student_id from public.enrolments e join public.students s on s.institute_id=e.institute_id and s.id=e.student_id
 where e.institute_id=target_institute_id and e.class_id=any(cids) and s.active and e.start_date<pend and (e.end_date is null or (e.end_date>m and e.end_date>e.start_date))
 union
 select f.class_id,f.student_id from public.fee_obligations f where f.institute_id=target_institute_id and f.class_id=any(cids) and f.period_start=m
 limit 201) x;
 if n>200 then raise exception 'Batch exceeds 200 student/class pairs' using errcode='22023',detail='BATCH_LIMIT'; end if;
 for rr in
 select e.class_id,e.student_id from public.enrolments e join public.students s on s.institute_id=e.institute_id and s.id=e.student_id
 where e.institute_id=target_institute_id and e.class_id=any(cids) and s.active and e.start_date<pend and (e.end_date is null or (e.end_date>m and e.end_date>e.start_date))
 union
 select f.class_id,f.student_id from public.fee_obligations f where f.institute_id=target_institute_id and f.class_id=any(cids) and f.period_start=m
 order by class_id,student_id
 loop
 select f.* into o from public.fee_obligations f where f.institute_id=target_institute_id and f.class_id=rr.class_id and f.student_id=rr.student_id and f.period_start=m;
 if found then
 existing:=existing+1;
 entries:=entries||jsonb_build_array(jsonb_build_object('class_id',rr.class_id,'student_id',rr.student_id,'status','EXISTING','obligation_id',o.id,'amount',o.amount));
 else
 q:=null; reason:=null;
 begin
 q:=app_private.monthly_fee_preview(target_institute_id,rr.class_id,rr.student_id,month_start);
 exception when invalid_parameter_value then
 get stacked diagnostics reason=pg_exception_detail;
 reason:=coalesce(nullif(reason,''),'FEE_PREVIEW_UNAVAILABLE');
 end;
 if q->>'status'='PREVIEW' then
 ready:=ready+1; total:=total+(q->>'amount')::numeric;
 entries:=entries||jsonb_build_array(jsonb_build_object('class_id',rr.class_id,'student_id',rr.student_id,'status','READY','preview',q));
 elsif q->>'status'='NO_ELIGIBLE_DAYS' then
 skipped:=skipped+1;
 entries:=entries||jsonb_build_array(jsonb_build_object('class_id',rr.class_id,'student_id',rr.student_id,'status','SKIPPED','reason','NO_ELIGIBLE_DAYS'));
 else
 blocked:=blocked+1;
 entries:=entries||jsonb_build_array(jsonb_build_object('class_id',rr.class_id,'student_id',rr.student_id,'status','BLOCKED','reason',coalesce(reason,q->>'status','FEE_PREVIEW_UNAVAILABLE')));
 end if;
 end if;
 end loop;
 return jsonb_build_object('status','PREVIEW','binding',false,'class_ids',cids,'month_start',m,'ready_count',ready,'existing_count',existing,'skipped_count',skipped,'blocked_count',blocked,'new_total',total,'currency','LKR','items',entries);
end $$;
create function public.preview_monthly_fee_batch(target_institute_id uuid,target_class_ids uuid[],month_start text)
returns jsonb language sql volatile security invoker set search_path='' as $$ select app_private.preview_monthly_fee_batch(target_institute_id,target_class_ids,month_start) $$;
revoke all on function app_private.preview_monthly_fee_batch(uuid,uuid[],text),public.preview_monthly_fee_batch(uuid,uuid[],text) from public,anon,authenticated;
grant execute on function app_private.preview_monthly_fee_batch(uuid,uuid[],text),public.preview_monthly_fee_batch(uuid,uuid[],text) to authenticated;
create table app_private.monthly_fee_batch_requests (
 institute_id uuid not null references public.institutes(id) on delete restrict,
 request_id uuid not null, actor_membership_id uuid not null,
 input_digest bytea not null check(octet_length(input_digest)=32),
 response jsonb not null, created_at timestamptz not null default now(),
 primary key(institute_id,request_id),
 foreign key(institute_id,actor_membership_id) references public.institute_memberships(institute_id,id) on delete restrict
);
alter table app_private.monthly_fee_batch_requests enable row level security;
revoke all on app_private.monthly_fee_batch_requests from public,anon,authenticated;
create function app_private.generate_monthly_fee_batch(target_institute_id uuid,target_class_ids uuid[],month_start text,target_request_id uuid,confirmed_preview jsonb,schedule_confirmed boolean)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; digest bytea; saved app_private.monthly_fee_batch_requests%rowtype; q jsonb; item jsonb; r jsonb; entries jsonb:='[]'; created integer:=0; existing integer:=0; skipped integer:=0; result jsonb;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 if not app_private.is_owner_admin(target_institute_id) then raise exception 'Owner authorization required' using errcode='42501'; end if;
 if target_request_id is null or schedule_confirmed is distinct from true or confirmed_preview is null or jsonb_typeof(confirmed_preview)<>'object' or octet_length(confirmed_preview::text)>2000000 then raise exception 'Request ID and confirmed calendar/preview required' using errcode='22023',detail='BATCH_CONFIRMATION_REQUIRED'; end if;
 if target_class_ids is null or coalesce(array_ndims(target_class_ids),0)<>1 or cardinality(target_class_ids) not between 1 and 20 then raise exception 'Select 1–20 classes' using errcode='22023'; end if;
 digest:=sha256(convert_to(jsonb_build_object('class_ids',target_class_ids,'month_start',month_start,'preview',confirmed_preview)::text,'UTF8'));
 select x.* into saved from app_private.monthly_fee_batch_requests x where x.institute_id=target_institute_id and x.request_id=target_request_id;
 if found then
 if saved.actor_membership_id is distinct from actor or saved.input_digest is distinct from digest then raise exception 'Batch request conflict' using errcode='22023',detail='BATCH_REQUEST_CONFLICT'; end if;
 return saved.response;
 end if;
 q:=app_private.preview_monthly_fee_batch(target_institute_id,target_class_ids,month_start);
 if q is distinct from confirmed_preview then raise exception 'Batch preview changed; refresh and reconfirm' using errcode='22023',detail='BATCH_PREVIEW_CHANGED'; end if;
 if (q->>'blocked_count')::integer>0 then raise exception 'Resolve blocked candidates before issuing batch' using errcode='22023',detail='BATCH_BLOCKED'; end if;
 for item in select value from jsonb_array_elements(q->'items') loop
 if item->>'status'='READY' then
 r:=app_private.generate_monthly_fee_obligation(target_institute_id,(item->>'class_id')::uuid,(item->>'student_id')::uuid,month_start,item->'preview',true);
 if r->>'status'<>'CREATED' then raise exception 'Batch generation changed unexpectedly'; end if;
 created:=created+1; entries:=entries||jsonb_build_array(jsonb_build_object('class_id',item->>'class_id','student_id',item->>'student_id','status','CREATED','obligation_id',r->'obligation'->>'id','amount',r->'obligation'->'amount'));
 elsif item->>'status'='EXISTING' then existing:=existing+1; entries:=entries||jsonb_build_array(item);
 elsif item->>'status'='SKIPPED' then skipped:=skipped+1; entries:=entries||jsonb_build_array(item);
 else raise exception 'Unexpected batch item';
 end if;
 end loop;
 result:=jsonb_build_object('status','COMPLETED','request_id',target_request_id,'created_count',created,'existing_count',existing,'skipped_count',skipped,'new_total',q->'new_total','currency','LKR','items',entries);
 insert into app_private.monthly_fee_batch_requests(institute_id,request_id,actor_membership_id,input_digest,response) values(target_institute_id,target_request_id,actor,digest,result);
 return result;
end $$;
create function public.generate_monthly_fee_batch(target_institute_id uuid,target_class_ids uuid[],month_start text,target_request_id uuid,confirmed_preview jsonb,schedule_confirmed boolean)
returns jsonb language sql volatile security invoker set search_path='' as $$ select app_private.generate_monthly_fee_batch(target_institute_id,target_class_ids,month_start,target_request_id,confirmed_preview,schedule_confirmed) $$;
revoke all on function app_private.generate_monthly_fee_batch(uuid,uuid[],text,uuid,jsonb,boolean),public.generate_monthly_fee_batch(uuid,uuid[],text,uuid,jsonb,boolean) from public,anon,authenticated;
grant execute on function app_private.generate_monthly_fee_batch(uuid,uuid[],text,uuid,jsonb,boolean),public.generate_monthly_fee_batch(uuid,uuid[],text,uuid,jsonb,boolean) to authenticated;
