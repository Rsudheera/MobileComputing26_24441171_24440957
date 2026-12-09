-- CLS-02 first slice: class catalogue, effective-dated fees/timetable and dated sessions.
-- Candidate only; review and reconcile preceding INS-02 migration before deployment.
create table public.classes (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null references public.institutes(id) on delete restrict,
 class_code text not null check (length(btrim(class_code)) between 1 and 50),
 name text not null check (length(btrim(name)) between 1 and 200),
 subject text not null check (length(btrim(subject)) between 1 and 120),
 grade_level text, batch text, capacity integer check (capacity>0),
 archived_at timestamptz, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(institute_id,class_code), unique(institute_id,id)
);
create table public.class_fee_settings (
 id uuid primary key default gen_random_uuid(), institute_id uuid not null,
 class_id uuid not null, amount numeric(12,2) not null check(amount>0), currency char(3) not null default 'LKR' check(currency='LKR'),
 fee_cycle text not null check(fee_cycle in ('MONTHLY','CUSTOM')),
 due_date_rule jsonb not null check(jsonb_typeof(due_date_rule)='object'),
 effective_from date not null, effective_to date,
 created_by_membership_id uuid not null, created_at timestamptz not null default now(),
 foreign key(institute_id,class_id) references public.classes(institute_id,id) on delete restrict,
 foreign key(institute_id,created_by_membership_id) references public.institute_memberships(institute_id,id) on delete restrict,
 check(effective_to is null or effective_to>effective_from), unique(institute_id,class_id,effective_from)
);
create table public.class_schedule_rules (
 id uuid primary key default gen_random_uuid(), institute_id uuid not null, class_id uuid not null,
 weekday smallint not null check(weekday between 1 and 7),
 start_local_time time not null, end_local_time time not null,
 venue_name text not null check(length(btrim(venue_name)) between 1 and 200),
 effective_from date not null, effective_to date, active boolean not null default true,
 created_at timestamptz not null default now(),
 foreign key(institute_id,class_id) references public.classes(institute_id,id) on delete restrict,
 check(end_local_time>start_local_time), check(effective_to is null or effective_to>effective_from),
 unique(institute_id,class_id,weekday,start_local_time,effective_from)
);
create table public.sessions (
 id uuid primary key default gen_random_uuid(), institute_id uuid not null, class_id uuid not null,
 session_date date not null, starts_at timestamptz not null, ends_at timestamptz not null,
 venue_name text not null check(length(btrim(venue_name)) between 1 and 200),
 status text not null default 'SCHEDULED' check(status in ('SCHEDULED','COMPLETED','CANCELLED','RESCHEDULED')),
 rescheduled_from_session_id uuid, finalised_at timestamptz,
 created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 unique(institute_id,id), unique(institute_id,class_id,id),
 foreign key(institute_id,class_id) references public.classes(institute_id,id) on delete restrict,
 foreign key(institute_id,class_id,rescheduled_from_session_id) references public.sessions(institute_id,class_id,id) on delete restrict,
 check(ends_at>starts_at), check(rescheduled_from_session_id is null or rescheduled_from_session_id<>id),
 check(finalised_at is null or status='COMPLETED')
);
create unique index sessions_live_start_idx on public.sessions(institute_id,class_id,starts_at) where status in ('SCHEDULED','COMPLETED');
create unique index sessions_single_replacement_idx on public.sessions(rescheduled_from_session_id) where rescheduled_from_session_id is not null;
create index sessions_calendar_idx on public.sessions(institute_id,session_date,starts_at);
create table public.session_change_history (
 id uuid primary key default gen_random_uuid(), institute_id uuid not null, session_id uuid not null,
 change_type text not null check(change_type in ('CANCEL','RESCHEDULE')),
 old_starts_at timestamptz not null, old_ends_at timestamptz not null,
 new_starts_at timestamptz, new_ends_at timestamptz,
 reason text not null check(length(btrim(reason)) between 1 and 500),
 changed_by_membership_id uuid not null, changed_at timestamptz not null default now(),
 foreign key(institute_id,session_id) references public.sessions(institute_id,id) on delete restrict,
 foreign key(institute_id,changed_by_membership_id) references public.institute_memberships(institute_id,id) on delete restrict,
 check(old_ends_at>old_starts_at),
 check((change_type='CANCEL' and new_starts_at is null and new_ends_at is null) or
 (change_type='RESCHEDULE' and new_starts_at is not null and new_ends_at is not null and new_ends_at>new_starts_at))
);
create index session_history_session_idx on public.session_change_history(institute_id,session_id);
-- Fee date ranges are half-open [from,to). Serialize and reject overlaps even for trusted writes.
create function app_private.guard_fee_period() returns trigger language plpgsql security invoker set search_path='' as $$
begin
 perform 1 from public.classes c where c.institute_id=new.institute_id and c.id=new.class_id for update;
 if not found then raise exception 'Class not found' using errcode='23503'; end if;
 if exists(select 1 from public.class_fee_settings f where f.institute_id=new.institute_id and f.class_id=new.class_id and f.id<>new.id
 and daterange(f.effective_from,f.effective_to,'[)') && daterange(new.effective_from,new.effective_to,'[)')) then raise exception 'Overlapping fee period' using errcode='23P01'; end if;
 return new;
end $$;
create trigger guard_fee_period before insert or update on public.class_fee_settings for each row execute function app_private.guard_fee_period();
revoke all on function app_private.guard_fee_period() from public,anon,authenticated;
-- All client reads tenant scoped; no direct client writes, no broad history access.
do $$ declare t text; begin
 foreach t in array array['classes','class_fee_settings','class_schedule_rules','sessions','session_change_history'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on public.%I from public,anon,authenticated',t);
 execute format('grant select on public.%I to authenticated',t);
 if t='session_change_history' then
 execute format('create policy tenant_read on public.%I for select to authenticated using (app_private.is_owner_admin(institute_id))',t);
 else
 execute format('create policy tenant_read on public.%I for select to authenticated using (app_private.is_active_member(institute_id))',t);
 end if;
 end loop;
end $$;
-- Teacher assignment table deferred until PER-03 teachers exist.
-- Trusted create/edit/archive, fee/timetable versioning, session generation/cancellation/rescheduling RPCs next.
