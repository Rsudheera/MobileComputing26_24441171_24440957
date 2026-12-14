-- PAY-02.3 candidate. Explicit owner-confirmed generation of one current-month obligation.
-- No scheduler, collection, adjustments, or client-controlled financial values.
create function app_private.generate_monthly_fee_obligation(target_institute_id uuid,target_class_id uuid,target_student_id uuid,month_start text,confirmed_preview jsonb,schedule_confirmed boolean)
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
 -- Conservative scope: one fee version must cover every billable class date.
 -- Ambiguous mid-month version changes and late-join deadlines remain blocked pending policy.
 if not found or f.effective_from>all_days[1] or (f.effective_to is not null and f.effective_to<=all_days[cardinality(all_days)]) then
   raise exception 'Multiple or missing fee versions in billing calendar' using errcode='22023',detail='FEE_VERSION_POLICY_REQUIRED';
 end if;
 if (quote->>'due_date')::date<covered_days[1] then
   raise exception 'Configured due date precedes first eligible class day' using errcode='22023',detail='LATE_JOIN_DUE_DATE_POLICY_REQUIRED';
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
 jsonb_build_object('obligation',to_jsonb(created),'schedule_confirmed',true,'calculation_version','MONTHLY_V1'));
 return jsonb_build_object('status','CREATED','obligation',to_jsonb(created));
end $$;
revoke all on function app_private.generate_monthly_fee_obligation(uuid,uuid,uuid,text,jsonb,boolean) from public,anon,authenticated;
grant execute on function app_private.generate_monthly_fee_obligation(uuid,uuid,uuid,text,jsonb,boolean) to authenticated;
create function public.generate_monthly_fee_obligation(target_institute_id uuid,target_class_id uuid,target_student_id uuid,month_start text,confirmed_preview jsonb,schedule_confirmed boolean)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.generate_monthly_fee_obligation(target_institute_id,target_class_id,target_student_id,month_start,confirmed_preview,schedule_confirmed)
$$;
revoke all on function public.generate_monthly_fee_obligation(uuid,uuid,uuid,text,jsonb,boolean) from public,anon,authenticated;
grant execute on function public.generate_monthly_fee_obligation(uuid,uuid,uuid,text,jsonb,boolean) to authenticated;
