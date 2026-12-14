-- PAY-03.2 candidate. Full obligation settlement, same student and tenant.
-- No client payment writer; allocation and header are committed together in PAY-03.3.
-- Refuse a nonempty pre-allocation ledger rather than silently orphaning history.
do $$ begin
 if exists(select 1 from public.payment_transactions) then
   raise exception 'Existing transactions require an explicit allocation migration' using errcode='55000';
 end if;
end $$;
alter table public.fee_obligations add constraint fee_obligations_tenant_student_id_key unique(institute_id,student_id,id);
create table public.payment_allocations (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null references public.institutes(id) on delete restrict,
 student_id uuid not null,
 transaction_id uuid not null,
 obligation_id uuid not null,
 amount numeric not null check(amount>0 and amount<=9999999999.99 and amount=round(amount,2)),
 created_at timestamptz not null default now(),
 unique(institute_id,id),
 unique(institute_id,obligation_id),
 foreign key(institute_id,student_id,transaction_id) references public.payment_transactions(institute_id,student_id,id) on delete restrict,
 foreign key(institute_id,student_id,obligation_id) references public.fee_obligations(institute_id,student_id,id) on delete restrict
);
create index payment_allocations_transaction_idx on public.payment_allocations(institute_id,transaction_id);
create index payment_allocations_student_idx on public.payment_allocations(institute_id,student_id);
alter table public.payment_allocations enable row level security;
revoke all on public.payment_allocations from public,anon,authenticated;
grant select on public.payment_allocations to authenticated;
create policy payment_allocations_payment_read on public.payment_allocations for select to authenticated
using(app_private.has_permission(institute_id,'PAYMENT_RECORD'));

-- Match the immutable obligation amount; zero-fee obligations do not receive cash.
-- Institute lock matches the header and existing supported writer lock ordering.
create function app_private.guard_payment_allocation_insert() returns trigger language plpgsql security invoker set search_path='' as $$
declare due_amount numeric;
begin
 perform 1 from public.institutes i where i.id=new.institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 select o.amount into due_amount from public.fee_obligations o
 where o.institute_id=new.institute_id and o.student_id=new.student_id and o.id=new.obligation_id;
 if not found then raise exception 'Obligation not found for student and institute' using errcode='23503'; end if;
 if due_amount<=0 or new.amount is distinct from due_amount then
   raise exception 'Allocation must settle a positive obligation in full' using errcode='23514';
 end if;
 return new;
end $$;
revoke all on function app_private.guard_payment_allocation_insert() from public,anon,authenticated;
create trigger guard_payment_allocation_insert before insert on public.payment_allocations
for each row execute function app_private.guard_payment_allocation_insert();

create function app_private.reject_payment_allocation_change() returns trigger language plpgsql security invoker set search_path='' as $$
begin
 raise exception 'Payment allocations are immutable' using errcode='55000';
end $$;
revoke all on function app_private.reject_payment_allocation_change() from public,anon,authenticated;
create trigger reject_payment_allocation_change before update or delete on public.payment_allocations
for each row execute function app_private.reject_payment_allocation_change();
create trigger reject_payment_allocation_truncate before truncate on public.payment_allocations
for each statement execute function app_private.reject_payment_allocation_change();

-- Deferred checks evaluate final transaction state, not intermediate insert order.
-- Trigger-only definer reads the complete ledger at commit even when the calling
-- session has lost SELECT permissions. No exposed entry point or write capability.
create function app_private.assert_payment_allocation_total() returns trigger language plpgsql security definer set search_path='' as $$
declare tx_id uuid; expected numeric; allocated numeric; n bigint;
begin
 if tg_table_name='payment_transactions' then tx_id:=new.id; else tx_id:=new.transaction_id; end if;
 select t.amount into expected from public.payment_transactions t where t.institute_id=new.institute_id and t.id=tx_id;
 if not found then raise exception 'Payment transaction not found' using errcode='23503'; end if;
 select count(*),coalesce(sum(a.amount),0) into n,allocated from public.payment_allocations a
 where a.institute_id=new.institute_id and a.transaction_id=tx_id;
 if n=0 or allocated is distinct from expected then
   raise exception 'Payment transaction must be fully allocated' using errcode='23514',detail='PAYMENT_ALLOCATION_TOTAL_MISMATCH';
 end if;
 return null;
end $$;
revoke all on function app_private.assert_payment_allocation_total() from public,anon,authenticated;
create constraint trigger payment_header_total_check after insert on public.payment_transactions
deferrable initially deferred for each row execute function app_private.assert_payment_allocation_total();
create constraint trigger payment_item_total_check after insert on public.payment_allocations
deferrable initially deferred for each row execute function app_private.assert_payment_allocation_total();
