-- PAY-03.1 candidate: cash payment transaction headers only.
-- No client writer, allocation, settlement, receipt document or notification is created here.
-- PAY-03.2 must enforce allocation totals at commit before any recording RPC is exposed.
create table public.payment_transactions (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null references public.institutes(id) on delete restrict,
 student_id uuid not null,
 collected_by_membership_id uuid not null,
 idempotency_key uuid not null,
 receipt_number text generated always as ('RCPT-' || upper(replace(id::text,'-',''))) stored not null,
 amount numeric not null check(amount>0 and amount<=999999999999.99 and amount=round(amount,2)),
 currency char(3) not null default 'LKR' check(currency='LKR'),
 method text not null default 'CASH' check(method='CASH'),
 external_reference text check(external_reference is null or (length(external_reference) between 1 and 120 and external_reference=btrim(external_reference) and external_reference !~ '[[:cntrl:]]')),
 collected_at timestamptz not null default now(),
 recorded_at timestamptz not null default now(),
 unique(institute_id,id),
 unique(institute_id,student_id,id),
 unique(institute_id,idempotency_key),
 unique(receipt_number),
 foreign key(institute_id,student_id) references public.students(institute_id,id) on delete restrict,
 foreign key(institute_id,collected_by_membership_id) references public.institute_memberships(institute_id,id) on delete restrict,
 check(isfinite(collected_at) and isfinite(recorded_at) and collected_at<=recorded_at)
);
create index payment_transactions_student_history_idx on public.payment_transactions(institute_id,student_id,collected_at desc,id);
create index payment_transactions_collection_idx on public.payment_transactions(institute_id,collected_at desc,id);
create index payment_transactions_collector_idx on public.payment_transactions(institute_id,collected_by_membership_id,collected_at desc,id);

alter table public.payment_transactions enable row level security;
revoke all on public.payment_transactions from public,anon,authenticated;
grant select on public.payment_transactions to authenticated;
create policy payment_transactions_payment_read on public.payment_transactions for select to authenticated
using(app_private.has_permission(institute_id,'PAYMENT_RECORD'));

-- Trusted inserts are serialized with established institute-scoped writes. The future
-- RPC must resolve the live collector via lock_people_actor and compute the amount
-- from selected obligations. This guard does not replace that authorization.
create function app_private.guard_payment_transaction_insert() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 perform 1 from public.institutes i where i.id=new.institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 perform 1 from public.institute_memberships m
 where m.institute_id=new.institute_id and m.id=new.collected_by_membership_id and m.status='ACTIVE'
 and (m.role='OWNER_ADMIN' or exists(select 1 from public.membership_permissions p where p.institute_id=m.institute_id and p.membership_id=m.id and p.permission_code='PAYMENT_RECORD'))
 for update;
 if not found then raise exception 'Active payment collector required' using errcode='42501'; end if;
 return new;
end $$;
revoke all on function app_private.guard_payment_transaction_insert() from public,anon,authenticated;
create trigger guard_payment_transaction_insert before insert on public.payment_transactions
for each row execute function app_private.guard_payment_transaction_insert();

create function app_private.reject_payment_transaction_change() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 raise exception 'Payment transactions are immutable' using errcode='55000';
end $$;
revoke all on function app_private.reject_payment_transaction_change() from public,anon,authenticated;
create trigger reject_payment_transaction_change before update or delete on public.payment_transactions
for each row execute function app_private.reject_payment_transaction_change();
create trigger reject_payment_transaction_truncate before truncate on public.payment_transactions
for each statement execute function app_private.reject_payment_transaction_change();
