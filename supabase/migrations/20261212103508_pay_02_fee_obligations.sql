-- PAY-02.2 candidate: immutable monthly fee obligation snapshots.
-- No generator or payment writer in this migration.
-- Composite references enforce class/tenant ownership of the fee configuration.
alter table public.class_fee_settings add constraint class_fee_settings_tenant_class_id_key unique(institute_id,class_id,id);

create table public.fee_obligations (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null references public.institutes(id) on delete restrict,
 class_id uuid not null,
 student_id uuid not null,
 period_start date not null check(extract(day from period_start)=1 and period_start>=date '2000-01-01' and period_start<date '2100-01-01'),
 period_end date not null check(period_end=(period_start+interval '1 month')::date),
 fee_setting_id uuid not null,
 policy_id uuid,
 policy_source text not null check(policy_source in ('SYSTEM_DEFAULT','INSTITUTE','CLASS')),
 reduced_fee_enabled boolean not null,
 eligibility_threshold integer not null check(eligibility_threshold between 0 and 100),
 reduced_fee_percent integer not null check(reduced_fee_percent between 0 and 100),
 scheduled_dates date[] not null,
 eligible_dates date[] not null,
 scheduled_days integer not null check(scheduled_days between 1 and 31),
 eligible_days integer not null check(eligible_days between 1 and scheduled_days),
 rate_percent integer not null check(rate_percent between 0 and 100),
 base_amount numeric(12,2) not null check(base_amount>0),
 amount numeric(12,2) not null check(amount>=0),
 currency char(3) not null default 'LKR' check(currency='LKR'),
 due_date date not null check(due_date>=period_start and due_date<period_end),
 created_by_membership_id uuid not null,
 created_at timestamptz not null default now(),
 unique(institute_id,id),
 unique(institute_id,student_id,class_id,period_start),
 foreign key(institute_id,class_id) references public.classes(institute_id,id) on delete restrict,
 foreign key(institute_id,student_id) references public.students(institute_id,id) on delete restrict,
 foreign key(institute_id,class_id,fee_setting_id) references public.class_fee_settings(institute_id,class_id,id) on delete restrict,
 foreign key(institute_id,policy_id) references public.monthly_fee_policies(institute_id,id) on delete restrict,
 foreign key(institute_id,created_by_membership_id) references public.institute_memberships(institute_id,id) on delete restrict,
 check((policy_source='SYSTEM_DEFAULT' and policy_id is null and reduced_fee_enabled and eligibility_threshold=50 and reduced_fee_percent=60) or (policy_source in ('INSTITUTE','CLASS') and policy_id is not null)),
 check(rate_percent=case when not reduced_fee_enabled or eligible_days*100>scheduled_days*eligibility_threshold then 100 else reduced_fee_percent end),
 check(amount=round(base_amount*rate_percent/100,2)),
 check(cardinality(scheduled_dates)=scheduled_days and cardinality(eligible_dates)=eligible_days and eligible_dates<@scheduled_dates)
);
create index fee_obligations_class_period_idx on public.fee_obligations(institute_id,class_id,period_start);
alter table public.fee_obligations enable row level security;
revoke all on public.fee_obligations from public,anon,authenticated;
grant select on public.fee_obligations to authenticated;
create policy fee_obligations_payment_read on public.fee_obligations for select to authenticated using(app_private.has_permission(institute_id,'PAYMENT_RECORD'));

-- Verify evidence structure and source identity on trusted insert; the future generator
-- must compute the snapshot from a confirmed complete calendar and hold institute lock.
create function app_private.guard_fee_obligation_insert() returns trigger language plpgsql security invoker set search_path='' as $$
declare p public.monthly_fee_policies%rowtype; f public.class_fee_settings%rowtype; expected_due integer;
begin
 perform 1 from public.institutes i where i.id=new.institute_id for update;
 if not found then raise exception 'Invalid obligation institute' using errcode='23503'; end if;
 if array_ndims(new.scheduled_dates) is distinct from 1 or array_ndims(new.eligible_dates) is distinct from 1
 or array_lower(new.scheduled_dates,1) is distinct from 1 or array_lower(new.eligible_dates,1) is distinct from 1
 or exists(select 1 from unnest(new.scheduled_dates||new.eligible_dates) as x(d) where d is null or d<new.period_start or d>=new.period_end)
 or new.scheduled_dates is distinct from array(select distinct d from unnest(new.scheduled_dates) as x(d) order by d)
 or new.eligible_dates is distinct from array(select distinct d from unnest(new.eligible_dates) as x(d) order by d) then
   raise exception 'Invalid obligation date evidence' using errcode='22023';
 end if;
 select x.* into f from public.class_fee_settings x where x.institute_id=new.institute_id and x.class_id=new.class_id and x.id=new.fee_setting_id;
 if not found or f.fee_cycle<>'MONTHLY' or f.amount<>new.base_amount or f.effective_from>new.eligible_dates[1] or (f.effective_to is not null and f.effective_to<=new.eligible_dates[1]) then
   raise exception 'Invalid fee setting snapshot' using errcode='22023';
 end if;
 if coalesce(f.due_date_rule->>'day','') !~ '^([1-9]|[12][0-9]|3[01])$' then raise exception 'Invalid due day' using errcode='22023'; end if;
 expected_due:=(f.due_date_rule->>'day')::integer;
 if new.due_date<>new.period_start+least(expected_due-1,new.period_end-new.period_start-1) then raise exception 'Invalid due date snapshot' using errcode='22023'; end if;
 if new.policy_id is not null then
   select x.* into p from public.monthly_fee_policies x where x.institute_id=new.institute_id and x.id=new.policy_id;
   if not found or p.mode<>'CUSTOM' or p.effective_from>new.period_start
     or (new.policy_source='CLASS' and p.class_id is distinct from new.class_id)
     or (new.policy_source='INSTITUTE' and p.class_id is not null)
     or p.reduced_fee_enabled is distinct from new.reduced_fee_enabled
     or p.eligibility_threshold is distinct from new.eligibility_threshold
     or p.reduced_fee_percent is distinct from new.reduced_fee_percent then
       raise exception 'Invalid fee policy snapshot' using errcode='22023';
   end if;
 end if;
 return new;
end $$;
revoke all on function app_private.guard_fee_obligation_insert() from public,anon,authenticated;
create trigger guard_fee_obligation_insert before insert on public.fee_obligations for each row execute function app_private.guard_fee_obligation_insert();

create function app_private.reject_fee_obligation_change() returns trigger language plpgsql security invoker set search_path='' as $$
begin
 raise exception 'Fee obligations are immutable' using errcode='55000';
end $$;
revoke all on function app_private.reject_fee_obligation_change() from public,anon,authenticated;
create trigger reject_fee_obligation_change before update or delete on public.fee_obligations for each row execute function app_private.reject_fee_obligation_change();
