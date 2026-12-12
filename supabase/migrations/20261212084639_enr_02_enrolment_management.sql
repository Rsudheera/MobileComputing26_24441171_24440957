-- ENR-02.1 candidate: enrolment history and guarded lifecycle.
-- Membership coverage is [start_date,end_date), regardless of terminal status.
create table public.enrolments (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null,
 student_id uuid not null,
 class_id uuid not null,
 start_date date not null check(isfinite(start_date)),
 end_date date check(end_date is null or isfinite(end_date)),
 status text not null default 'ACTIVE' check(status in ('ACTIVE','WITHDRAWN','COMPLETED')),
 created_by_membership_id uuid not null,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(institute_id,id),
 foreign key(institute_id,student_id) references public.students(institute_id,id) on delete restrict,
 foreign key(institute_id,class_id) references public.classes(institute_id,id) on delete restrict,
 foreign key(institute_id,created_by_membership_id) references public.institute_memberships(institute_id,id) on delete restrict,
 check(end_date is null or end_date>=start_date),
 check(status='ACTIVE' or end_date is not null),
 check(status<>'ACTIVE' or end_date is null or end_date>start_date),
 check(status<>'COMPLETED' or end_date>start_date),
 check(updated_at>=created_at)
);
create index enrolments_student_idx on public.enrolments(institute_id,student_id,start_date,class_id);
create index enrolments_class_idx on public.enrolments(institute_id,class_id,start_date,student_id);
alter table public.enrolments enable row level security;
revoke all on public.enrolments from public,anon,authenticated;
grant select on public.enrolments to authenticated;
create policy enrolment_authorized_read on public.enrolments for select to authenticated using(app_private.has_permission(institute_id,'ENROLMENT_MANAGE'));

-- Trusted RPCs lock institute then membership, student then class. Additional
-- class lock serializes pair checks; never rely on status alone for overlap.
create function app_private.guard_enrolment_period() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 if tg_op='UPDATE' then
  if (old.id,old.institute_id,old.student_id,old.class_id,old.start_date,old.created_by_membership_id,old.created_at) is distinct from
     (new.id,new.institute_id,new.student_id,new.class_id,new.start_date,new.created_by_membership_id,new.created_at) then
   raise exception 'Enrolment identity and start date are immutable' using errcode='22023'; end if;
  if old.status<>'ACTIVE' and (old.end_date,old.status) is distinct from (new.end_date,new.status) then
   raise exception 'Closed enrolment is immutable' using errcode='22023'; end if;
  if old.end_date is not null and (new.end_date is null or new.end_date>old.end_date) then
   raise exception 'Enrolment end date cannot be extended' using errcode='22023'; end if;
 end if;
 perform 1 from public.classes c where c.institute_id=new.institute_id and c.id=new.class_id for update;
 if not found then raise exception 'Class not found' using errcode='23503'; end if;
 if exists(select 1 from public.enrolments e where e.institute_id=new.institute_id and e.student_id=new.student_id and e.class_id=new.class_id and e.id<>new.id
 and daterange(e.start_date,e.end_date,'[)') && daterange(new.start_date,new.end_date,'[)')) then
 raise exception 'Overlapping enrolment in the same class' using errcode='23P01',detail='ENROLMENT_PERIOD_CONFLICT'; end if;
 return new;
end $$;
revoke all on function app_private.guard_enrolment_period() from public,anon,authenticated;
create trigger guard_enrolment_period before insert or update on public.enrolments for each row execute function app_private.guard_enrolment_period();

-- Existing archive RPCs retain all their other guards. Future privileged
-- writers must follow the same institute lock protocol.
create function app_private.guard_enrolment_archive() returns trigger
language plpgsql security invoker set search_path='' as $$
declare local_today date; blocked boolean;
begin
 select (now() at time zone i.timezone)::date into local_today from public.institutes i where i.id=old.institute_id;
 if tg_table_name='students' then
  if not old.active or new.active then return new; end if;
  select exists(select 1 from public.enrolments e where e.institute_id=old.institute_id and e.student_id=old.id and (e.end_date is null or (e.end_date>local_today and e.end_date>e.start_date))) into blocked;
 else
  if old.archived_at is not null or new.archived_at is null then return new; end if;
  select exists(select 1 from public.enrolments e where e.institute_id=old.institute_id and e.class_id=old.id and (e.end_date is null or (e.end_date>local_today and e.end_date>e.start_date))) into blocked;
 end if;
 if blocked then raise exception 'End current and future enrolments before archive' using errcode='22023'; end if;
 return new;
end $$;
revoke all on function app_private.guard_enrolment_archive() from public,anon,authenticated;
create trigger guard_student_enrolment_archive before update of active on public.students for each row execute function app_private.guard_enrolment_archive();
create trigger guard_class_enrolment_archive before update of archived_at on public.classes for each row execute function app_private.guard_enrolment_archive();

create function app_private.enrolment_operation(target_institute_id uuid,operation text,payload jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare actor uuid; sid uuid; cid uuid; eid uuid; d1 date; d2 date; local_today date; terminal text; allowed text[];
 old_row public.enrolments%rowtype; new_row public.enrolments%rowtype; before_state jsonb; after_state jsonb;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'ENROLMENT_MANAGE');
 select (now() at time zone i.timezone)::date into local_today from public.institutes i where i.id=target_institute_id;
 if operation is null or operation not in ('CREATE_ENROLMENT','WITHDRAW_ENROLMENT','COMPLETE_ENROLMENT') or payload is null or jsonb_typeof(payload)<>'object' or octet_length(payload::text)>16000 then raise exception 'Invalid enrolment operation' using errcode='22023'; end if;
 allowed:=case when operation='CREATE_ENROLMENT' then array['student_id','class_id','start_date','end_date'] else array['enrolment_id','end_date'] end;
 if exists(select 1 from jsonb_object_keys(payload) k(key) where not(k.key=any(allowed))) then raise exception 'Unexpected enrolment field' using errcode='22023'; end if;
 if operation='CREATE_ENROLMENT' then
  if jsonb_typeof(payload->'student_id') is distinct from 'string' or jsonb_typeof(payload->'class_id') is distinct from 'string' or jsonb_typeof(payload->'start_date') is distinct from 'string' or (payload->>'start_date') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Invalid enrolment identity or start date' using errcode='22023'; end if;
  begin sid:=(payload->>'student_id')::uuid; cid:=(payload->>'class_id')::uuid; d1:=(payload->>'start_date')::date;
  exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow then raise exception 'Invalid enrolment identity or date' using errcode='22023'; end;
 else
  if jsonb_typeof(payload->'enrolment_id') is distinct from 'string' then raise exception 'Invalid enrolment ID' using errcode='22023'; end if;
  begin eid:=(payload->>'enrolment_id')::uuid; exception when invalid_text_representation then raise exception 'Invalid enrolment ID' using errcode='22023'; end;
  select e.* into old_row from public.enrolments e where e.institute_id=target_institute_id and e.id=eid;
  if not found then raise exception 'Enrolment not found' using errcode='22023'; end if;
  sid:=old_row.student_id; cid:=old_row.class_id; d1:=old_row.start_date;
 end if;
 if payload?'end_date' and payload->'end_date'<>'null'::jsonb then
  if jsonb_typeof(payload->'end_date') is distinct from 'string' or (payload->>'end_date') !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Invalid end date' using errcode='22023'; end if;
  begin d2:=(payload->>'end_date')::date; exception when invalid_datetime_format or datetime_field_overflow then raise exception 'Invalid end date' using errcode='22023'; end;
 end if;
 -- Existing locks protect archive checks and serialize all same-tenant writes.
 perform 1 from public.students s where s.institute_id=target_institute_id and s.id=sid and (operation<>'CREATE_ENROLMENT' or s.active) for update;
 if not found then raise exception 'Active student not found' using errcode='22023'; end if;
 perform 1 from public.classes c where c.institute_id=target_institute_id and c.id=cid and (operation<>'CREATE_ENROLMENT' or c.archived_at is null) for update;
 if not found then raise exception 'Active class not found' using errcode='22023'; end if;
 if operation='CREATE_ENROLMENT' then
  if d1<local_today or (d2 is not null and d2<=d1) then raise exception 'Invalid enrolment period' using errcode='22023'; end if;
  insert into public.enrolments(institute_id,student_id,class_id,start_date,end_date,created_by_membership_id)
  values(target_institute_id,sid,cid,d1,d2,actor) returning * into new_row;
 else
  select e.* into old_row from public.enrolments e where e.institute_id=target_institute_id and e.id=eid for update;
  terminal:=case when operation='WITHDRAW_ENROLMENT' then 'WITHDRAWN' else 'COMPLETED' end;
  if d2 is null then raise exception 'End date required' using errcode='22023'; end if;
  if old_row.status=terminal and old_row.end_date=d2 then return jsonb_build_object('id',eid,'operation',operation,'status',terminal,'end_date',d2); end if;
  if old_row.status<>'ACTIVE' or d2<d1 or (old_row.end_date is not null and d2>old_row.end_date) then raise exception 'Cannot change closed enrolment or extend period' using errcode='22023'; end if;
  -- Allow closing an already elapsed planned period unchanged, not rewriting history.
  if d2<local_today and d2 is distinct from old_row.end_date then raise exception 'Retroactive enrolment changes are not supported' using errcode='22023'; end if;
  if terminal='COMPLETED' and (d2<=d1 or d2>local_today) then raise exception 'Completion requires elapsed nonempty coverage' using errcode='22023'; end if;
  before_state:=jsonb_build_object('student_id',sid,'class_id',cid,'start_date',d1,'end_date',old_row.end_date,'status',old_row.status);
  update public.enrolments set end_date=d2,status=terminal,updated_at=greatest(clock_timestamp(),old_row.updated_at)
  where institute_id=target_institute_id and id=eid returning * into new_row;
 end if;
 after_state:=jsonb_build_object('student_id',sid,'class_id',cid,'start_date',new_row.start_date,'end_date',new_row.end_date,'status',new_row.status);
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,operation,'enrolments',new_row.id,before_state,after_state);
 return jsonb_build_object('id',new_row.id,'operation',operation,'status',new_row.status,'end_date',new_row.end_date);
end $$;
revoke all on function app_private.enrolment_operation(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function app_private.enrolment_operation(uuid,text,jsonb) to authenticated;
create function public.enrolment_operation(target_institute_id uuid,operation text,payload jsonb)
returns jsonb language sql volatile security invoker set search_path='' as $$ select app_private.enrolment_operation(target_institute_id,operation,payload) $$;
revoke all on function public.enrolment_operation(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.enrolment_operation(uuid,text,jsonb) to authenticated;
