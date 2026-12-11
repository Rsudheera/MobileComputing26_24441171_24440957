-- PER-03.4 strict teacher conflict prevention review candidate.
-- Existing public class/assignment RPCs and grants remain unchanged.
-- Existing trusted mutations hold the institute lock before inserting rows.
-- Each trigger checks the proposed inserted row against both effective
-- timetable and dated session calendars. No override is enabled.
create function app_private.assert_teacher_time_conflicts(
 target_institute uuid, new_assignment uuid, new_rule uuid, new_session uuid
) returns void language plpgsql volatile security invoker set search_path='' as $$
declare
 tz text; today date;
begin
 -- Serializes normal RPCs and trusted inserts using the same tenant lock.
 select i.timezone into tz from public.institutes i where i.id=target_institute for update;
 if not found then raise exception 'Institute not found' using errcode='23503'; end if;
 today:=(now() at time zone tz)::date;

 -- Live dated sessions: compare actual UTC instants, not wall-clock strings.
 -- A teacher participates only on a date contained in their assignment.
 -- Ignore cancelled/rescheduled predecessors and elapsed sessions.
 if (new_assignment is not null or new_session is not null) and exists(
  select 1 from public.class_teacher_assignments a
  join public.class_teacher_assignments b on b.institute_id=a.institute_id
   and b.teacher_id=a.teacher_id and b.class_id<>a.class_id
  join public.sessions s on s.institute_id=a.institute_id and s.class_id=a.class_id
   and s.session_date>=a.effective_from and (a.effective_to is null or s.session_date<a.effective_to)
  join public.sessions q on q.institute_id=b.institute_id and q.class_id=b.class_id
   and q.session_date>=b.effective_from and (b.effective_to is null or q.session_date<b.effective_to)
  where a.institute_id=target_institute
    and (a.id=new_assignment or b.id=new_assignment or s.id=new_session or q.id=new_session)
    and s.status in ('SCHEDULED','COMPLETED') and q.status in ('SCHEDULED','COMPLETED')
    and s.ends_at>now() and q.ends_at>now()
    and s.starts_at<q.ends_at and q.starts_at<s.ends_at
 ) then
  raise exception 'Teacher session conflict: overlapping dated sessions'
   using errcode='23P01', detail='TEACHER_SESSION_CONFLICT';
 end if;

 -- Weekly timetable: only conflict if the four effective intervals intersect
 -- on an actual matching weekday on/after the institute-local current date.
 -- Half-open dates and times permit adjacent periods and back-to-back lessons.
 if (new_assignment is not null or new_rule is not null) and exists(
  select 1 from public.class_teacher_assignments a
  join public.class_teacher_assignments b on b.institute_id=a.institute_id
   and b.teacher_id=a.teacher_id and b.class_id<>a.class_id
  join public.class_schedule_rules r on r.institute_id=a.institute_id and r.class_id=a.class_id and r.active
  join public.class_schedule_rules q on q.institute_id=b.institute_id and q.class_id=b.class_id and q.active
   and q.weekday=r.weekday and r.start_local_time<q.end_local_time and q.start_local_time<r.end_local_time
  cross join lateral (
    select greatest(today,a.effective_from,b.effective_from,r.effective_from,q.effective_from) as lo,
      least(coalesce(a.effective_to,'infinity'::date),coalesce(b.effective_to,'infinity'::date),
            coalesce(r.effective_to,'infinity'::date),coalesce(q.effective_to,'infinity'::date)) as hi
  ) as w
  where a.institute_id=target_institute
    and (a.id=new_assignment or b.id=new_assignment or r.id=new_rule or q.id=new_rule)
    and w.lo<w.hi
    and w.lo+((r.weekday::integer-extract(isodow from w.lo)::integer+7)%7)<w.hi
 ) then
  raise exception 'Teacher timetable conflict: overlapping recurring classes'
   using errcode='23P01', detail='TEACHER_TIMETABLE_CONFLICT';
 end if;

 -- Mixed calendar: a dated session must not overlap a prospective occurrence
 -- of another assigned class. If that exact occurrence already exists in
 -- sessions (ANY status), its dated status/time is authoritative, matching
 -- recurring generation's no-recreation rule. Thus a cancelled original
 -- releases its concrete time, and a moved replacement is checked above.
 if exists(
  select 1 from public.class_teacher_assignments a
  join public.class_teacher_assignments b on b.institute_id=a.institute_id
   and b.teacher_id=a.teacher_id and b.class_id<>a.class_id
  join public.class_schedule_rules r on r.institute_id=a.institute_id and r.class_id=a.class_id and r.active
  join public.sessions s on s.institute_id=b.institute_id and s.class_id=b.class_id
   and s.status in ('SCHEDULED','COMPLETED')
   and s.session_date>=a.effective_from and (a.effective_to is null or s.session_date<a.effective_to)
   and s.session_date>=b.effective_from and (b.effective_to is null or s.session_date<b.effective_to)
   and s.session_date>=r.effective_from and (r.effective_to is null or s.session_date<r.effective_to)
   and r.weekday=extract(isodow from s.session_date)
  cross join lateral (
    select (s.session_date+r.start_local_time) at time zone tz as planned_start,
           (s.session_date+r.end_local_time) at time zone tz as planned_end
  ) as w
  where a.institute_id=target_institute
    and (a.id=new_assignment or b.id=new_assignment or r.id=new_rule or s.id=new_session)
    and s.ends_at>now() and w.planned_end>now()
    and w.planned_start<w.planned_end
    and (w.planned_start at time zone tz)=s.session_date+r.start_local_time
    and (w.planned_end at time zone tz)=s.session_date+r.end_local_time
    and s.starts_at<w.planned_end and w.planned_start<s.ends_at
    and not exists(select 1 from public.sessions x where x.institute_id=r.institute_id
      and x.class_id=r.class_id and x.starts_at=w.planned_start)
 ) then
  raise exception 'Teacher calendar conflict: dated session overlaps a recurring class'
   using errcode='23P01', detail='TEACHER_CALENDAR_CONFLICT';
 end if;
end $$;
revoke all on function app_private.assert_teacher_time_conflicts(uuid,uuid,uuid,uuid) from public,anon,authenticated;

-- AFTER INSERT sees the inserted row and all other committed rows. A raised
-- exception rolls back the parent RPC, including any preceding version close,
-- reschedule history, generated sessions and audit events.
-- Normal supported UPDATEs only shorten effective periods or cancel/move
-- originals; they cannot introduce a new conflict. Future writers that
-- expand/reassign periods or modify live session times must use these guards.
create function app_private.guard_teacher_calendar_insert() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 if tg_table_name='class_teacher_assignments' then
  perform app_private.assert_teacher_time_conflicts(new.institute_id,new.id,null,null);
 elsif tg_table_name='class_schedule_rules' then
  perform app_private.assert_teacher_time_conflicts(new.institute_id,null,new.id,null);
 elsif tg_table_name='sessions' then
  perform app_private.assert_teacher_time_conflicts(new.institute_id,null,null,new.id);
 else
  raise exception 'Unexpected teacher calendar trigger table';
 end if;
 return new;
end $$;
revoke all on function app_private.guard_teacher_calendar_insert() from public,anon,authenticated;
create trigger guard_teacher_calendar_assignment after insert on public.class_teacher_assignments
 for each row execute function app_private.guard_teacher_calendar_insert();
create trigger guard_teacher_calendar_rule after insert on public.class_schedule_rules
 for each row execute function app_private.guard_teacher_calendar_insert();
create trigger guard_teacher_calendar_session after insert on public.sessions
 for each row execute function app_private.guard_teacher_calendar_insert();

-- Dated calendar lookup supports tenant/class/assignment date joins.
create index sessions_teacher_calendar_idx on public.sessions(institute_id,class_id,session_date,starts_at,ends_at)
 where status in ('SCHEDULED','COMPLETED');
create index class_schedule_teacher_calendar_idx on public.class_schedule_rules(institute_id,class_id,weekday,effective_from)
 where active;
