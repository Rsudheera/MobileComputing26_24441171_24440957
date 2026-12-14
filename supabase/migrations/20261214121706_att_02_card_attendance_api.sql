-- ATT-02.2: atomic online card check-in, one row and audit per student/session.
-- Development timing policy: local session day, SCHEDULED, before ends_at.
-- No client timestamp, no offline check-in, no late threshold.
create function app_private.record_card_attendance(target_institute_id uuid,target_class_id uuid,target_session_id uuid,qr_token text,recording_method text)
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
 outcome:='RECORDED';
 end if;
 return jsonb_build_object('status',outcome,'valid',true,'recorded',true,'created',outcome='RECORDED',
 'attendance',to_jsonb(existing),'student_code',eligibility->>'student_code','student_name',eligibility->>'student_name');
end $$;
revoke all on function app_private.record_card_attendance(uuid,uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function app_private.record_card_attendance(uuid,uuid,uuid,text,text) to authenticated;
create function public.record_card_attendance(target_institute_id uuid,target_class_id uuid,target_session_id uuid,qr_token text,recording_method text)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.record_card_attendance(target_institute_id,target_class_id,target_session_id,qr_token,recording_method)
$$;
revoke all on function public.record_card_attendance(uuid,uuid,uuid,text,text) from public,anon,authenticated;
grant execute on function public.record_card_attendance(uuid,uuid,uuid,text,text) to authenticated;
