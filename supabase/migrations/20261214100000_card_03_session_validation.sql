-- CARD-03.1 / ATT-01: nonbinding, online selected-session card validation.
-- The internal evaluator is called only after live attendance authorization
-- and institute locking. ATT-02 must re-run it within the attendance write.
create function app_private.evaluate_class_card(target_institute_id uuid,target_class_id uuid,target_session_id uuid,qr_token text)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare sess public.sessions%rowtype; card app_private.class_card_tokens%rowtype;
 o public.fee_obligations%rowtype; student public.students%rowtype; enrolment_id uuid;
 tz text; checked_at timestamptz:=clock_timestamp(); local_today date; result_code text; base jsonb;
begin
 -- Resolve only the selected institute's session. Foreign IDs and nonexistent
 -- IDs are indistinguishable; require explicit class selection.
 select s.* into sess from public.sessions s where s.institute_id=target_institute_id and s.id=target_session_id and s.class_id=target_class_id;
 if not found then return jsonb_build_object('status','INVALID_SESSION','valid',false,'binding',false); end if;
 if sess.status not in ('SCHEDULED','COMPLETED') or sess.finalised_at is not null then
 return jsonb_build_object('status','SESSION_NOT_OPEN','valid',false,'binding',false); end if;
 if not exists(select 1 from public.classes c where c.institute_id=target_institute_id and c.id=target_class_id and c.archived_at is null) then
 return jsonb_build_object('status','CLASS_INACTIVE','valid',false,'binding',false); end if;
 if qr_token is null or octet_length(qr_token)<>64 or qr_token !~ '^[0-9a-f]{64}$' then
 return jsonb_build_object('status','INVALID_TOKEN','valid',false,'binding',false); end if;
 -- Exact opaque digest possession is needed even to learn WRONG_INSTITUTE.
 -- No other tenant, student, card or payment identifiers are disclosed.
 select c.* into card from app_private.class_card_tokens c where c.token_digest=app_private.class_card_token_digest(qr_token);
 if not found then return jsonb_build_object('status','UNKNOWN_CARD','valid',false,'binding',false); end if;
 if card.institute_id<>target_institute_id then return jsonb_build_object('status','WRONG_INSTITUTE','valid',false,'binding',false); end if;
 select x.* into o from public.fee_obligations x where x.institute_id=target_institute_id and x.id=card.obligation_id;
 if not found then raise exception 'Card entitlement missing' using errcode='55000'; end if;
 if o.class_id<>target_class_id then return jsonb_build_object('status','WRONG_CLASS','valid',false,'binding',false); end if;
 select i.timezone into tz from public.institutes i where i.id=target_institute_id;
 local_today:=(checked_at at time zone tz)::date;
 result_code:=app_private.class_card_status(card,local_today,o.period_end);
 if result_code<>'ACTIVE' then return jsonb_build_object('status',result_code,'valid',false,'binding',false); end if;
 -- Session's local date is authoritative. Do not silently extend a paid
 -- immutable snapshot to newly added/rescheduled dates or other months.
 if sess.session_date<o.period_start or sess.session_date>=o.period_end
 or not coalesce(sess.session_date=any(o.eligible_dates),false) then
 return jsonb_build_object('status','OUTSIDE_COVERAGE','valid',false,'binding',false); end if;
 select s.* into student from public.students s where s.institute_id=target_institute_id and s.id=o.student_id;
 if not found or not student.active then return jsonb_build_object('status','STUDENT_INACTIVE','valid',false,'binding',false); end if;
 select e.id into enrolment_id from public.enrolments e where e.institute_id=target_institute_id and e.student_id=o.student_id
 and e.class_id=target_class_id and e.start_date<=sess.session_date and (e.end_date is null or e.end_date>sess.session_date);
 if not found then return jsonb_build_object('status','ENROLMENT_INACTIVE','valid',false,'binding',false); end if;
 if not exists(select 1 from public.payment_allocations a join public.payment_transactions t
 on t.institute_id=a.institute_id and t.student_id=a.student_id and t.id=a.transaction_id
 where a.institute_id=target_institute_id and a.obligation_id=o.id and a.student_id=o.student_id and o.amount>0 and a.amount=o.amount) then
 return jsonb_build_object('status','PAYMENT_REQUIRED','valid',false,'binding',false); end if;
 -- VALID means the card is eligible for the selected session, not that
 -- attendance has been written or that a future session is open for check-in.
 return jsonb_build_object('status','VALID','valid',true,'binding',false,
 'institute_id',target_institute_id,'class_id',target_class_id,'session_id',sess.id,'session_date',sess.session_date,
 'card_id',card.id,'card_version',card.version,'obligation_id',o.id,'enrolment_id',enrolment_id,
 'student_id',student.id,'student_code',student.student_code,'student_name',student.full_name,
 'period_start',o.period_start,'period_end',o.period_end,'checked_at',checked_at,'session_is_today',sess.session_date=local_today);
end $$;
revoke all on function app_private.evaluate_class_card(uuid,uuid,uuid,text) from public,anon,authenticated;

create function app_private.validate_class_card(target_institute_id uuid,target_class_id uuid,target_session_id uuid,qr_token text)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
begin
 perform app_private.lock_people_actor(target_institute_id,'ATTENDANCE_RECORD');
 return app_private.evaluate_class_card(target_institute_id,target_class_id,target_session_id,qr_token);
end $$;
revoke all on function app_private.validate_class_card(uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function app_private.validate_class_card(uuid,uuid,uuid,text) to authenticated;
create function public.validate_class_card(target_institute_id uuid,target_class_id uuid,target_session_id uuid,qr_token text)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.validate_class_card(target_institute_id,target_class_id,target_session_id,qr_token)
$$;
revoke all on function public.validate_class_card(uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.validate_class_card(uuid,uuid,uuid,text) to authenticated;
