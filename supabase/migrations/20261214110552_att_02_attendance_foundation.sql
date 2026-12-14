-- ATT-02.1: private attendance storage for QR and manual token check-in.
-- No public writer/read API yet. ATT-02.2 must authorize and evaluate the raw
-- token atomically before inserting. ATT-03/04 extend methods/status explicitly.
create table app_private.attendance_records (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null,
 class_id uuid not null,
 session_id uuid not null,
 student_id uuid not null,
 enrolment_id uuid not null,
 obligation_id uuid not null,
 card_id uuid not null,
 status text not null default 'PRESENT' check(status='PRESENT'),
 method text not null check(method in ('QR_SCAN','TOKEN_INPUT')),
 recorded_by_membership_id uuid not null,
 recorded_at timestamptz not null default clock_timestamp() check(isfinite(recorded_at)),
 unique(institute_id,id),
 unique(institute_id,session_id,student_id),
 foreign key(institute_id,class_id,session_id) references public.sessions(institute_id,class_id,id) on delete restrict,
 foreign key(institute_id,student_id) references public.students(institute_id,id) on delete restrict,
 foreign key(institute_id,enrolment_id) references public.enrolments(institute_id,id) on delete restrict,
 foreign key(institute_id,student_id,obligation_id) references public.fee_obligations(institute_id,student_id,id) on delete restrict,
 foreign key(institute_id,obligation_id,card_id) references app_private.class_card_tokens(institute_id,obligation_id,id) on delete restrict,
 foreign key(institute_id,recorded_by_membership_id) references public.institute_memberships(institute_id,id) on delete restrict
);
create index attendance_student_idx on app_private.attendance_records(institute_id,student_id,session_id);
create index attendance_class_idx on app_private.attendance_records(institute_id,class_id,session_id);
create index attendance_enrolment_idx on app_private.attendance_records(institute_id,enrolment_id);
create index attendance_obligation_card_idx on app_private.attendance_records(institute_id,obligation_id,card_id);
create index attendance_recorder_idx on app_private.attendance_records(institute_id,recorded_by_membership_id);
alter table app_private.attendance_records enable row level security;
revoke all on app_private.attendance_records from public,anon,authenticated;

-- Defense in depth for privileged future writers. Caller authorization and
-- exact token possession must still be checked by the future recording RPC.
create function app_private.guard_attendance_insert() returns trigger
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
 select c.* into card from app_private.class_card_tokens c where c.institute_id=new.institute_id and c.obligation_id=new.obligation_id and c.id=new.card_id;
 if not found or app_private.class_card_status(card,(checked_at at time zone tz)::date,o.period_end)<>'ACTIVE' then
 raise exception 'Card is not active' using errcode='23514',detail='ATTENDANCE_CARD_INACTIVE'; end if;
 if not exists(select 1 from public.payment_allocations a join public.payment_transactions t on t.institute_id=a.institute_id and t.student_id=a.student_id and t.id=a.transaction_id
 where a.institute_id=new.institute_id and a.obligation_id=o.id and a.student_id=o.student_id and o.amount>0 and a.amount=o.amount) then
 raise exception 'Full settlement required' using errcode='23514',detail='ATTENDANCE_PAYMENT_REQUIRED'; end if;
 -- Trusted server clock; do not accept a caller-supplied timestamp. Actual
 -- check-in window is a separate policy enforced by the future writer.
 new.recorded_at:=checked_at;
 return new;
end $$;
revoke all on function app_private.guard_attendance_insert() from public,anon,authenticated;
create trigger guard_attendance_insert before insert on app_private.attendance_records for each row execute function app_private.guard_attendance_insert();

create function app_private.reject_attendance_change() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 raise exception 'Attendance history cannot be edited or removed in this slice' using errcode='55000';
end $$;
revoke all on function app_private.reject_attendance_change() from public,anon,authenticated;
create trigger reject_attendance_change before update or delete on app_private.attendance_records for each row execute function app_private.reject_attendance_change();
create trigger reject_attendance_truncate before truncate on app_private.attendance_records for each statement execute function app_private.reject_attendance_change();

-- Until the held-session correction workflow exists, prevent a schedule
-- cancellation/reschedule from silently invalidating a recorded check-in.
create function app_private.guard_attended_session_change() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if (new.status in ('CANCELLED','RESCHEDULED') or
 (new.institute_id,new.class_id,new.id,new.session_date,new.starts_at,new.ends_at) is distinct from
 (old.institute_id,old.class_id,old.id,old.session_date,old.starts_at,old.ends_at))
 and exists(select 1 from app_private.attendance_records a where a.institute_id=old.institute_id and a.session_id=old.id) then
 raise exception 'Session has recorded attendance' using errcode='55000',detail='SESSION_HAS_ATTENDANCE';
 end if;
 return new;
end $$;
revoke all on function app_private.guard_attended_session_change() from public,anon,authenticated;
create trigger guard_attended_session_change before update on public.sessions for each row execute function app_private.guard_attended_session_change();
