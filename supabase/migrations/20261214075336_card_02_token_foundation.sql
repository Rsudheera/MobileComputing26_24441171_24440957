-- CARD-02.1: private card-token foundation, no public issuance or scan API.
-- Positive full-payment allocation is the source of entitlement.
-- Store only a SHA-256 digest; raw token is returned by a future issuance API.
create table app_private.class_card_tokens (
 id uuid primary key default gen_random_uuid(),
 institute_id uuid not null references public.institutes(id) on delete restrict,
 obligation_id uuid not null,
 token_digest bytea not null check(octet_length(token_digest)=32),
 issued_by_membership_id uuid not null,
 issued_at timestamptz not null default now() check(isfinite(issued_at)),
 unique(institute_id,id),
 unique(institute_id,obligation_id),
 unique(token_digest),
 foreign key(institute_id,obligation_id) references public.payment_allocations(institute_id,obligation_id) on delete restrict,
 foreign key(institute_id,issued_by_membership_id) references public.institute_memberships(institute_id,id) on delete restrict
);
alter table app_private.class_card_tokens enable row level security;
revoke all on app_private.class_card_tokens from public,anon,authenticated;

-- PostgreSQL gen_random_uuid uses cryptographically strong randomness.
-- Two independent v4 UUIDs yield 244 random bits (version/variant bits fixed).
-- Encode without delimiters; no student, class, period or payment identifiers.
create function app_private.generate_class_card_token() returns text
language sql volatile security invoker set search_path='' as $$
 select replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','')
$$;
revoke all on function app_private.generate_class_card_token() from public,anon,authenticated;

create function app_private.class_card_token_digest(raw_token text) returns bytea
language plpgsql immutable security invoker set search_path='' as $$
begin
 if raw_token is null or length(raw_token)<>64 or raw_token !~ '^[0-9a-f]{64}$' then
   raise exception 'Invalid card token format' using errcode='22023';
 end if;
 return sha256(convert_to(raw_token,'UTF8'));
end $$;
revoke all on function app_private.class_card_token_digest(text) from public,anon,authenticated;

-- Initial issuance rows immutable. Lifecycle transitions and replacement
-- history will be introduced explicitly before any public issuance is enabled.
create function app_private.reject_class_card_token_change() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 raise exception 'Card token records are immutable' using errcode='55000';
end $$;
revoke all on function app_private.reject_class_card_token_change() from public,anon,authenticated;
create trigger reject_class_card_token_change before update or delete on app_private.class_card_tokens
for each row execute function app_private.reject_class_card_token_change();
create trigger reject_class_card_token_truncate before truncate on app_private.class_card_tokens
for each statement execute function app_private.reject_class_card_token_change();
