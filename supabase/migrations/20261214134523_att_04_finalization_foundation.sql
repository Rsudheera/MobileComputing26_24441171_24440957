-- ATT-04.1: protected finalization evidence and explicit absence storage.
-- No public finalization or correction writer yet. Future writer must confirm
-- a held session and materialize the complete register in one transaction.
alter table app_private.attendance_records
 alter column obligation_id drop not null,
 drop constraint attendance_records_status_check,
 drop constraint attendance_records_method_check,
 drop constraint attendance_records_card_method_check,
 add constraint attendance_records_status_method_check check(
 (status='PRESENT' and obligation_id is not null and
 ((method='MANUAL_ROSTER' and card_id is null) or
  (method in ('QR_SCAN','TOKEN_INPUT') and card_id is not null)))
 or (status='ABSENT' and method='FINALIZATION' and obligation_id is null and card_id is null));

create table app_private.session_finalizations (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null,
 class_id uuid not null,
 session_id uuid not null,
 finalised_by_membership_id uuid not null,
 finalised_at timestamptz not null check(isfinite(finalised_at)),
 unique(institute_id,id),
 unique(institute_id,session_id),
 foreign key(institute_id,class_id,session_id) references public.sessions(institute_id,class_id,id) on delete restrict,
 foreign key(institute_id,finalised_by_membership_id) references public.institute_memberships(institute_id,id) on delete restrict
);
create index session_finalizations_session_idx on app_private.session_finalizations(institute_id,class_id,session_id);
create index session_finalizations_actor_idx on app_private.session_finalizations(institute_id,finalised_by_membership_id);
alter table app_private.session_finalizations enable row level security;
revoke all on app_private.session_finalizations from public,anon,authenticated;
create function app_private.guard_finalization_insert() returns trigger
language plpgsql security invoker set search_path='' as $$
declare sess public.sessions%rowtype;
begin
 perform 1 from public.institutes i where i.id=new.institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 if not exists(select 1 from public.institute_memberships m where m.institute_id=new.institute_id
 and m.id=new.finalised_by_membership_id and m.status='ACTIVE' and
 (m.role='OWNER_ADMIN' or exists(select 1 from public.membership_permissions p where p.institute_id=m.institute_id and p.membership_id=m.id and p.permission_code='ATTENDANCE_RECORD'))) then
 raise exception 'Attendance permission required' using errcode='42501'; end if;
 select s.* into sess from public.sessions s where s.institute_id=new.institute_id and s.class_id=new.class_id and s.id=new.session_id;
 if not found or sess.status<>'COMPLETED' or sess.finalised_at is null or sess.finalised_at is distinct from new.finalised_at
 or sess.ends_at>new.finalised_at or new.finalised_at>clock_timestamp() then
 raise exception 'Held session finalization required' using errcode='23514',detail='ATTENDANCE_FINALIZATION_REQUIRED'; end if;
 return new;
end $$;
revoke all on function app_private.guard_finalization_insert() from public,anon,authenticated;
create trigger guard_finalization_insert before insert on app_private.session_finalizations for each row execute function app_private.guard_finalization_insert();
create trigger reject_finalization_change before update or delete on app_private.session_finalizations for each row execute function app_private.reject_attendance_change();
create trigger reject_finalization_truncate before truncate on app_private.session_finalizations for each statement execute function app_private.reject_attendance_change();

-- Finalized session identity and closure cannot be changed, even for an empty register.
create function app_private.guard_finalized_session_change() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if (new.institute_id,new.class_id,new.id,new.session_date,new.starts_at,new.ends_at,new.status,new.finalised_at) is distinct from
 (old.institute_id,old.class_id,old.id,old.session_date,old.starts_at,old.ends_at,old.status,old.finalised_at)
 and exists(select 1 from app_private.session_finalizations f where f.institute_id=old.institute_id and f.session_id=old.id) then
 raise exception 'Finalized session cannot be reopened or rescheduled' using errcode='55000',detail='SESSION_ALREADY_FINALIZED';
 end if;
 return new;
end $$;
revoke all on function app_private.guard_finalized_session_change() from public,anon,authenticated;
create trigger guard_finalized_session_change before update on public.sessions for each row execute function app_private.guard_finalized_session_change();

create or replace function app_private.guard_attendance_insert() returns trigger
language plpgsql security invoker set search_path='' as $$
declare sess public.sessions%rowtype; card app_private.class_card_tokens%rowtype;
 o public.fee_obligations%rowtype; f app_private.session_finalizations%rowtype; tz text; checked_at timestamptz;
begin
 select i.timezone into tz from public.institutes i where i.id=new.institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 checked_at:=clock_timestamp();
 if not exists(select 1 from public.institute_memberships m where m.institute_id=new.institute_id
 and m.id=new.recorded_by_membership_id and m.status='ACTIVE' and
 (m.role='OWNER_ADMIN' or exists(select 1 from public.membership_permissions p where p.institute_id=m.institute_id and p.membership_id=m.id and p.permission_code='ATTENDANCE_RECORD'))) then
 raise exception 'Attendance permission required' using errcode='42501'; end if;
 select s.* into sess from public.sessions s where s.institute_id=new.institute_id and s.class_id=new.class_id and s.id=new.session_id;
 if new.method='FINALIZATION' then
   if not found or sess.status<>'COMPLETED' or sess.finalised_at is null or sess.ends_at>checked_at then
     raise exception 'Held session finalization required' using errcode='23514',detail='ATTENDANCE_FINALIZATION_REQUIRED';
   end if;
   select x.* into f from app_private.session_finalizations x
   where x.institute_id=new.institute_id and x.class_id=new.class_id and x.session_id=new.session_id
     and x.finalised_at=sess.finalised_at and x.finalised_by_membership_id=new.recorded_by_membership_id;
   if not found then
     raise exception 'Matching finalization required' using errcode='23514',detail='ATTENDANCE_FINALIZATION_REQUIRED';
   end if;
   if not exists(select 1 from public.enrolments e where e.institute_id=new.institute_id and e.id=new.enrolment_id
     and e.student_id=new.student_id and e.class_id=new.class_id
     and e.start_date<=sess.session_date and (e.end_date is null or e.end_date>sess.session_date)) then
     raise exception 'Invalid historical enrolment' using errcode='23514',detail='ATTENDANCE_ENROLMENT_INACTIVE';
   end if;
   -- Absence is not a payment decision. Row constraints require no card/obligation.
   new.recorded_at:=f.finalised_at;
   return new;
 end if;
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
