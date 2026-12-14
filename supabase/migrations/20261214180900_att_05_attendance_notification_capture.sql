-- ATT-05.1: transactional capture for new authoritative attendance only.
-- Preserve the existing writer contracts and permissions; no dispatch or backfill.

create or replace function app_private.record_card_attendance(target_institute_id uuid,target_class_id uuid,target_session_id uuid,qr_token text,recording_method text)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; eligibility jsonb; existing app_private.attendance_records%rowtype;
 sess public.sessions%rowtype; tz text; checked_at timestamptz; outcome text;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'ATTENDANCE_RECORD');
 if recording_method is null or recording_method not in ('QR_SCAN','TOKEN_INPUT') then
 raise exception 'Invalid attendance recording method' using errcode='22023',detail='INVALID_ATTENDANCE_METHOD'; end if;
 -- A previously valid preview is never a credential for a write.
 eligibility:=app_private.evaluate_class_card(target_institute_id,target_class_id,target_session_id,qr_token);
 if eligibility->>'status'<>'VALID' then
 return eligibility||jsonb_build_object('recorded',false,'created',false,'attendance',null);
 end if;
 -- Existing record is returned unchanged for an eligible current token,
 -- including a replacement version or another authorized recorder.
 select a.* into existing from app_private.attendance_records a
 where a.institute_id=target_institute_id and a.session_id=target_session_id
 and a.student_id=(eligibility->>'student_id')::uuid;
 if found then
 outcome:='ALREADY_MARKED';
 else
 select s.* into sess from public.sessions s where s.institute_id=target_institute_id and s.class_id=target_class_id and s.id=target_session_id;
 select i.timezone into tz from public.institutes i where i.id=target_institute_id;
 checked_at:=clock_timestamp();
 if sess.status<>'SCHEDULED' or sess.finalised_at is not null or sess.session_date<>(checked_at at time zone tz)::date or checked_at>=sess.ends_at then
 return jsonb_build_object('status','CHECK_IN_NOT_OPEN','valid',false,'binding',false,'recorded',false,'created',false,'attendance',null);
 end if;
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,obligation_id,card_id,method,recorded_by_membership_id)
 values(target_institute_id,target_class_id,target_session_id,(eligibility->>'student_id')::uuid,
 (eligibility->>'enrolment_id')::uuid,(eligibility->>'obligation_id')::uuid,(eligibility->>'card_id')::uuid,recording_method,actor)
 returning * into existing;
 -- Guard timestamps at insertion. If the boundary passed since evaluation,
 -- raise and roll back the row; no false success or audit.
 if (existing.recorded_at at time zone tz)::date<>sess.session_date or existing.recorded_at>=sess.ends_at then
 raise exception 'Check-in window closed' using errcode='22023',detail='CHECK_IN_NOT_OPEN'; end if;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'RECORD_CARD_ATTENDANCE','attendance_records',existing.id,null,to_jsonb(existing));
 perform app_private.capture_notification_event(target_institute_id,'ATTENDANCE_PRESENT',existing.id);
 outcome:='RECORDED';
 end if;
 return jsonb_build_object('status',outcome,'valid',true,'recorded',true,'created',outcome='RECORDED',
 'attendance',to_jsonb(existing),'student_code',eligibility->>'student_code','student_name',eligibility->>'student_name');
end $$;
revoke all on function app_private.record_card_attendance(uuid,uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function app_private.record_card_attendance(uuid,uuid,uuid,text,text) to authenticated;

create or replace function app_private.record_manual_attendance(target_institute_id uuid,target_class_id uuid,target_session_id uuid,target_student_id uuid,reason_code text)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; sess public.sessions%rowtype; student public.students%rowtype; o public.fee_obligations%rowtype;
 existing app_private.attendance_records%rowtype; enrolment_id uuid; tz text; checked_at timestamptz; outcome text; rejection text;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'ATTENDANCE_RECORD');
 if reason_code is null or reason_code not in ('CARD_NOT_AVAILABLE','CARD_UNREADABLE','CARD_NOT_ISSUED') then
 raise exception 'Invalid manual attendance reason' using errcode='22023',detail='INVALID_MANUAL_ATTENDANCE_REASON'; end if;
 select s.* into sess from public.sessions s where s.institute_id=target_institute_id and s.class_id=target_class_id and s.id=target_session_id;
 if not found then rejection:='INVALID_SESSION';
 elsif sess.status not in ('SCHEDULED','COMPLETED') or sess.finalised_at is not null then rejection:='SESSION_NOT_OPEN';
 elsif not exists(select 1 from public.classes c where c.institute_id=target_institute_id and c.id=target_class_id and c.archived_at is null) then rejection:='CLASS_INACTIVE';
 else
 select s.* into student from public.students s where s.institute_id=target_institute_id and s.id=target_student_id;
 if not found then rejection:='STUDENT_NOT_FOUND';
 elsif not student.active then rejection:='STUDENT_INACTIVE';
 else
 select e.id into enrolment_id from public.enrolments e where e.institute_id=target_institute_id and e.class_id=target_class_id and e.student_id=target_student_id
 and e.start_date<=sess.session_date and (e.end_date is null or e.end_date>sess.session_date);
 if not found then rejection:='ENROLMENT_INACTIVE';
 else
 select x.* into o from public.fee_obligations x where x.institute_id=target_institute_id and x.class_id=target_class_id and x.student_id=target_student_id and x.period_start<=sess.session_date and x.period_end>sess.session_date;
 if not found or o.amount<=0 then rejection:='PAYMENT_REQUIRED';
 elsif not coalesce(sess.session_date=any(o.eligible_dates),false) then rejection:='OUTSIDE_COVERAGE';
 elsif not exists(select 1 from public.payment_allocations a join public.payment_transactions t
 on t.institute_id=a.institute_id and t.student_id=a.student_id and t.id=a.transaction_id
 where a.institute_id=target_institute_id and a.obligation_id=o.id and a.student_id=target_student_id and a.amount=o.amount) then rejection:='PAYMENT_REQUIRED';
 end if;
 end if;
 end if;
 end if;
 if rejection is not null then
 return jsonb_build_object('status',rejection,'valid',false,'binding',false,'recorded',false,'created',false,'attendance',null);
 end if;
 select a.* into existing from app_private.attendance_records a where a.institute_id=target_institute_id and a.session_id=target_session_id and a.student_id=target_student_id;
 if found then outcome:='ALREADY_MARKED';
 else
 select i.timezone into tz from public.institutes i where i.id=target_institute_id;
 checked_at:=clock_timestamp();
 if sess.status<>'SCHEDULED' or sess.session_date<>(checked_at at time zone tz)::date or checked_at>=sess.ends_at then
 return jsonb_build_object('status','CHECK_IN_NOT_OPEN','valid',false,'binding',false,'recorded',false,'created',false,'attendance',null);
 end if;
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,obligation_id,card_id,method,recorded_by_membership_id)
 values(target_institute_id,target_class_id,target_session_id,target_student_id,enrolment_id,o.id,null,'MANUAL_ROSTER',actor)
 returning * into existing;
 if (existing.recorded_at at time zone tz)::date<>sess.session_date or existing.recorded_at>=sess.ends_at then
 raise exception 'Check-in window closed' using errcode='22023',detail='CHECK_IN_NOT_OPEN'; end if;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'RECORD_MANUAL_ATTENDANCE','attendance_records',existing.id,null,to_jsonb(existing)||jsonb_build_object('manual_reason',reason_code));
 perform app_private.capture_notification_event(target_institute_id,'ATTENDANCE_PRESENT',existing.id);
 outcome:='RECORDED';
 end if;
 return jsonb_build_object('status',outcome,'valid',true,'recorded',true,'created',outcome='RECORDED',
 'attendance',to_jsonb(existing),'student_code',student.student_code,'student_name',student.full_name);
end $$;
revoke all on function app_private.record_manual_attendance(uuid,uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function app_private.record_manual_attendance(uuid,uuid,uuid,uuid,text) to authenticated;

create or replace function app_private.finalize_session_attendance(target_institute_id uuid,target_class_id uuid,target_session_id uuid,confirmed_preview_token text,held_session_confirmed boolean)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; p jsonb; stamp timestamptz; f app_private.session_finalizations%rowtype; a app_private.attendance_records%rowtype; before_session jsonb;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'ATTENDANCE_RECORD');
 if held_session_confirmed is distinct from true or confirmed_preview_token is null or confirmed_preview_token !~ '^[0-9a-f]{64}$' then
 raise exception 'Explicit held-session confirmation and preview required' using errcode='22023',detail='FINALIZATION_CONFIRMATION_REQUIRED'; end if;
 p:=app_private.evaluate_session_finalization(target_institute_id,target_class_id,target_session_id);
 if p->>'status'<>'PREVIEW' then return p; end if;
 if p->>'confirmation_token' is distinct from confirmed_preview_token then
 return jsonb_build_object('status','PREVIEW_CHANGED','finalized',false,'created',false); end if;
 select to_jsonb(s) into before_session from public.sessions s where s.institute_id=target_institute_id and s.id=target_session_id;
 stamp:=clock_timestamp();
 update public.sessions set status='COMPLETED',finalised_at=stamp,updated_at=stamp
 where institute_id=target_institute_id and class_id=target_class_id and id=target_session_id;
 insert into app_private.session_finalizations(institute_id,class_id,session_id,finalised_by_membership_id,finalised_at,roster_manifest,confirmation_token)
 values(target_institute_id,target_class_id,target_session_id,actor,stamp,p->'roster',confirmed_preview_token) returning * into f;
 for a in
 insert into app_private.attendance_records(institute_id,class_id,session_id,student_id,enrolment_id,status,method,recorded_by_membership_id)
 select target_institute_id,target_class_id,target_session_id,(x->>'student_id')::uuid,(x->>'enrolment_id')::uuid,'ABSENT','FINALIZATION',actor
 from jsonb_array_elements(f.roster_manifest) x where x->>'attendance_status'='NOT_MARKED'
 returning *
 loop
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'RECORD_ABSENCE','attendance_records',a.id,null,to_jsonb(a));
 perform app_private.capture_notification_event(target_institute_id,'ATTENDANCE_ABSENT',a.id);
 end loop;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'FINALIZE_SESSION_ATTENDANCE','sessions',target_session_id,before_session,
 (select to_jsonb(s) from public.sessions s where s.institute_id=target_institute_id and s.id=target_session_id)
 ||jsonb_build_object('finalization_id',f.id,'summary',app_private.finalization_result(f,'FINALIZED')->'summary'));
 return app_private.finalization_result(f,'FINALIZED');
end $$;
revoke all on function app_private.finalize_session_attendance(uuid,uuid,uuid,text,boolean) from public,anon,authenticated;
grant execute on function app_private.finalize_session_attendance(uuid,uuid,uuid,text,boolean) to authenticated;
