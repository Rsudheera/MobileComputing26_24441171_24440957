-- ATT-03.2: paid roster attendance without a usable card; no entitlement override.
-- Keep existing row shape/audit snapshots unchanged.
alter table app_private.attendance_records
 alter column card_id drop not null,
 drop constraint attendance_records_method_check,
 add constraint attendance_records_method_check check(method in ('QR_SCAN','TOKEN_INPUT','MANUAL_ROSTER')),
 add constraint attendance_records_card_method_check check(
 (method='MANUAL_ROSTER' and card_id is null) or
 (method in ('QR_SCAN','TOKEN_INPUT') and card_id is not null));
create or replace function app_private.guard_attendance_insert() returns trigger
language plpgsql security invoker set search_path='' as $$
declare sess public.sessions%rowtype; card app_private.class_card_tokens%rowtype;
 o public.fee_obligations%rowtype; tz text; checked_at timestamptz;
begin
 select i.timezone into tz from public.institutes i where i.id=new.institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 checked_at:=clock_timestamp();
 if not exists(select 1 from public.institute_memberships m where m.institute_id=new.institute_id
 and m.id=new.recorded_by_membership_id and m.status='ACTIVE' and
 (m.role='OWNER_ADMIN' or exists(select 1 from public.membership_permissions p where p.institute_id=m.institute_id and p.membership_id=m.id and p.permission_code='ATTENDANCE_RECORD'))) then
 raise exception 'Attendance permission required' using errcode='42501'; end if;
 select s.* into sess from public.sessions s where s.institute_id=new.institute_id and s.class_id=new.class_id and s.id=new.session_id;
 if not found or sess.status not in ('SCHEDULED','COMPLETED') or sess.finalised_at is not null then
 raise exception 'Session is not open' using errcode='23514',detail='ATTENDANCE_SESSION_NOT_OPEN'; end if;
 if not exists(select 1 from public.classes c where c.institute_id=new.institute_id and c.id=new.class_id and c.archived_at is null)
 or not exists(select 1 from public.students s where s.institute_id=new.institute_id and s.id=new.student_id and s.active)
 or not exists(select 1 from public.enrolments e where e.institute_id=new.institute_id and e.id=new.enrolment_id and e.student_id=new.student_id and e.class_id=new.class_id
 and e.start_date<=sess.session_date and (e.end_date is null or e.end_date>sess.session_date)) then
 raise exception 'Invalid attendance enrolment' using errcode='23514',detail='ATTENDANCE_ENROLMENT_INACTIVE'; end if;
 select x.* into o from public.fee_obligations x where x.institute_id=new.institute_id and x.id=new.obligation_id and x.student_id=new.student_id and x.class_id=new.class_id;
 if not found or sess.session_date<o.period_start or sess.session_date>=o.period_end or not coalesce(sess.session_date=any(o.eligible_dates),false) then
 raise exception 'Invalid attendance coverage' using errcode='23514',detail='ATTENDANCE_OUTSIDE_COVERAGE'; end if;
 if new.method in ('QR_SCAN','TOKEN_INPUT') then
 select c.* into card from app_private.class_card_tokens c where c.institute_id=new.institute_id and c.obligation_id=new.obligation_id and c.id=new.card_id;
 if not found or app_private.class_card_status(card,(checked_at at time zone tz)::date,o.period_end)<>'ACTIVE' then
 raise exception 'Card is not active' using errcode='23514',detail='ATTENDANCE_CARD_INACTIVE'; end if;
 end if;
 if not exists(select 1 from public.payment_allocations a join public.payment_transactions t on t.institute_id=a.institute_id and t.student_id=a.student_id and t.id=a.transaction_id
 where a.institute_id=new.institute_id and a.obligation_id=o.id and a.student_id=o.student_id and o.amount>0 and a.amount=o.amount) then
 raise exception 'Full settlement required' using errcode='23514',detail='ATTENDANCE_PAYMENT_REQUIRED'; end if;
 -- Trusted server clock; do not accept a caller-supplied timestamp. Actual
 -- check-in window is a separate policy enforced by the future writer.
 new.recorded_at:=checked_at;
 return new;
end $$;

revoke all on function app_private.guard_attendance_insert() from public,anon,authenticated;

create function app_private.record_manual_attendance(target_institute_id uuid,target_class_id uuid,target_session_id uuid,target_student_id uuid,reason_code text)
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
 outcome:='RECORDED';
 end if;
 return jsonb_build_object('status',outcome,'valid',true,'recorded',true,'created',outcome='RECORDED',
 'attendance',to_jsonb(existing),'student_code',student.student_code,'student_name',student.full_name);
end $$;
revoke all on function app_private.record_manual_attendance(uuid,uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function app_private.record_manual_attendance(uuid,uuid,uuid,uuid,text) to authenticated;
create function public.record_manual_attendance(target_institute_id uuid,target_class_id uuid,target_session_id uuid,target_student_id uuid,reason_code text)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.record_manual_attendance(target_institute_id,target_class_id,target_session_id,target_student_id,reason_code)
$$;
revoke all on function public.record_manual_attendance(uuid,uuid,uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.record_manual_attendance(uuid,uuid,uuid,uuid,text) to authenticated;
