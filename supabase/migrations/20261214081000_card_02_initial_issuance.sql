-- CARD-02.2 candidate: authorized initial issuance, gated until lifecycle.
-- No client execute until replacement/revocation and safe delivery are ready.
create function app_private.issue_class_card(target_institute_id uuid,target_obligation_id uuid)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; o public.fee_obligations%rowtype; card app_private.class_card_tokens%rowtype;
 student public.students%rowtype; cls public.classes%rowtype; local_today date; coverage_day date;
 completion_time timestamptz; tz text; names jsonb; raw_token text; outcome text;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 select x.* into o from public.fee_obligations x where x.institute_id=target_institute_id and x.id=target_obligation_id;
 if not found then raise exception 'Fee obligation not found' using errcode='22023',detail='CARD_OBLIGATION_NOT_FOUND'; end if;
 select t.collected_at into completion_time from public.payment_allocations a
 join public.payment_transactions t on t.institute_id=a.institute_id and t.student_id=a.student_id and t.id=a.transaction_id
 where a.institute_id=target_institute_id and a.obligation_id=o.id and a.student_id=o.student_id and a.amount=o.amount and o.amount>0;
 if not found then raise exception 'Full positive settlement required' using errcode='22023',detail='CARD_PAYMENT_REQUIRED'; end if;
 select i.timezone into tz from public.institutes i where i.id=target_institute_id;
 local_today:=(clock_timestamp() at time zone tz)::date;
 select s.* into student from public.students s where s.institute_id=target_institute_id and s.id=o.student_id;
 select c.* into cls from public.classes c where c.institute_id=target_institute_id and c.id=o.class_id;
 if not student.active or cls.archived_at is not null or o.period_end<=local_today then
   raise exception 'Card coverage is no longer eligible' using errcode='22023',detail='CARD_COVERAGE_INACTIVE';
 end if;
 -- Require at least one remaining fee-covered date with live date-effective
 -- enrolment. Do not infer entitlement from status alone or from payment alone.
 select min(d.day) into coverage_day from unnest(o.eligible_dates) d(day)
 where d.day>=local_today and exists(
   select 1 from public.enrolments e where e.institute_id=target_institute_id
     and e.student_id=o.student_id and e.class_id=o.class_id
     and e.start_date<=d.day and (e.end_date is null or e.end_date>d.day));
 if coverage_day is null then raise exception 'No remaining covered enrolment date' using errcode='22023',detail='CARD_COVERAGE_INACTIVE'; end if;
 -- Names reflect effective assignment on first remaining covered date.
 -- No contact fields, no teacher directory permission expansion.
 select coalesce(jsonb_agg(n.full_name order by n.full_name,n.id),'[]'::jsonb) into names
 from (select distinct t.id,t.full_name from public.class_teacher_assignments a
 join public.teachers t on t.institute_id=a.institute_id and t.id=a.teacher_id
 where a.institute_id=target_institute_id and a.class_id=o.class_id
   and a.effective_from<=coverage_day and (a.effective_to is null or a.effective_to>coverage_day) and t.active) n;
 select c.* into card from app_private.class_card_tokens c where c.institute_id=target_institute_id and c.obligation_id=o.id;
 if found then
   outcome:='EXISTING';
 else
   -- Institute lock serializes supported issuers. Digest uniqueness fails
   -- closed on an improbable collision, leaving no partial issuance.
   raw_token:=app_private.generate_class_card_token();
   insert into app_private.class_card_tokens(institute_id,obligation_id,token_digest,issued_by_membership_id)
   values(target_institute_id,o.id,app_private.class_card_token_digest(raw_token),actor) returning * into card;
   outcome:='CREATED';
   insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
   values(target_institute_id,actor,'ISSUE_CLASS_CARD','class_card_tokens',card.id,null,
     jsonb_build_object('card_id',card.id,'obligation_id',o.id,'student_id',o.student_id,'class_id',o.class_id,
     'period_start',o.period_start,'period_end',o.period_end));
 end if;
 return jsonb_build_object('status',outcome,'card_id',card.id,'obligation_id',o.id,'student_id',o.student_id,
   'student_code',student.student_code,'student_name',student.full_name,'class_id',o.class_id,'class_name',cls.name,
   'teacher_names',names,'teacher_assignment_date',coverage_day,
   'payment_completion_at',completion_time,'payment_completion_date',(completion_time at time zone tz)::date,
   'period_start',o.period_start,'period_end',o.period_end,'issued_at',card.issued_at,'qr_token',raw_token);
end $$;
revoke all on function app_private.issue_class_card(uuid,uuid) from public,anon,authenticated;
create function public.issue_class_card(target_institute_id uuid,target_obligation_id uuid)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.issue_class_card(target_institute_id,target_obligation_id)
$$;
revoke all on function public.issue_class_card(uuid,uuid) from public,anon,authenticated;
-- Deliberately no authenticated grant until CARD-02.3 replaces lifecycle guard.
