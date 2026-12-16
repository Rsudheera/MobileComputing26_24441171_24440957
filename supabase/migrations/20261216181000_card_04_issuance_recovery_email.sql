-- CARD-01/04: recoverable paid cards and private email outbox.
-- No raw token storage, real provider, scheduled dispatch or historical backfill.
create table app_private.class_card_recovery_keys (
 institute_id uuid primary key references public.institutes(id) on delete restrict,
 key_bytes bytea not null check(octet_length(key_bytes)=32)
);
create table app_private.class_card_artifact_sources (
 institute_id uuid not null, card_id uuid not null,
 metadata jsonb not null check(jsonb_typeof(metadata)='object' and not(metadata ?| array['qr_token','token_digest','key_bytes'])),
 created_at timestamptz not null default now(),
 primary key(institute_id,card_id),
 foreign key(institute_id,card_id) references app_private.class_card_tokens(institute_id,id) on delete restrict
);
alter table app_private.class_card_recovery_keys enable row level security;
alter table app_private.class_card_artifact_sources enable row level security;
revoke all on app_private.class_card_recovery_keys,app_private.class_card_artifact_sources from public,anon,authenticated;
-- RFC 2104 HMAC-SHA256 (fixed 32-byte secret); no pgcrypto dependency.
create function app_private.class_card_hmac(k bytea,msg bytea) returns bytea
language plpgsql immutable strict security invoker set search_path='' as $$
declare ipad bytea:=decode(repeat('36',64),'hex'); opad bytea:=decode(repeat('5c',64),'hex'); i integer;
begin
 if octet_length(k)<>32 then raise exception 'Invalid HMAC key length'; end if;
 for i in 0..31 loop
 ipad:=set_byte(ipad,i,get_byte(k,i)#54);
 opad:=set_byte(opad,i,get_byte(k,i)#92);
 end loop;
 return sha256(opad||sha256(ipad||msg));
end $$;
create function app_private.derive_class_card_token(i uuid,c uuid,initialize boolean default false)
returns text language plpgsql volatile security invoker set search_path='' as $$
declare k bytea;
begin
 if initialize then
 insert into app_private.class_card_recovery_keys(institute_id,key_bytes)
 values(i,sha256(convert_to(gen_random_uuid()::text||gen_random_uuid()::text||gen_random_uuid()::text,'UTF8'))) on conflict(institute_id) do nothing;
 end if;
 select x.key_bytes into k from app_private.class_card_recovery_keys x where x.institute_id=i;
 if not found then return null; end if;
 return encode(app_private.class_card_hmac(k,convert_to('class-card:v1:'||i::text||':'||c::text,'UTF8')),'hex');
end $$;
revoke all on function app_private.class_card_hmac(bytea,bytea),app_private.derive_class_card_token(uuid,uuid,boolean) from public,anon,authenticated;
create table app_private.class_card_email_jobs (
 institute_id uuid not null, card_id uuid not null,
 recipient_id uuid references public.student_notification_recipients(id) on delete restrict,
 status text not null check(status in ('QUEUED','RETRY_WAIT','FAILED','SIMULATED_SENT','CANCELLED')),
 failure_code text, attempt_count integer not null default 0 check(attempt_count between 0 and 3),
 available_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 primary key(institute_id,card_id),
 foreign key(institute_id,card_id) references app_private.class_card_tokens(institute_id,id) on delete restrict,
 check(status not in ('QUEUED','RETRY_WAIT','SIMULATED_SENT') or recipient_id is not null)
);
alter table app_private.class_card_email_jobs enable row level security;
revoke all on app_private.class_card_email_jobs from public,anon,authenticated;
create function app_private.resolve_class_card_email_recipient(i uuid,sid uuid) returns uuid
language sql stable security invoker set search_path='' as $$
 select r.id from public.student_notification_recipients r
 where r.institute_id=i and r.student_id=sid and r.purpose='CARD' and r.channel='EMAIL' and r.active
 and r.permission_status in ('RECORDED','NOT_REQUIRED') and r.contact_verified_at is not null
 and ((r.recipient_type='STUDENT' and exists(select 1 from public.students s where s.institute_id=i and s.id=sid and s.active and s.email=r.destination))
 or (r.recipient_type='GUARDIAN' and exists(select 1 from public.student_guardians l join public.guardians g on g.institute_id=l.institute_id and g.id=l.guardian_id where l.institute_id=i and l.student_id=sid and l.guardian_id=r.guardian_id and l.active and g.active and g.email=r.destination)))
$$;
create function app_private.capture_class_card_artifact(i uuid,c uuid,info jsonb) returns void
language plpgsql volatile security invoker set search_path='' as $$
declare recipient uuid; missing_teacher boolean;
begin
 insert into app_private.class_card_artifact_sources(institute_id,card_id,metadata) values(i,c,info);
 recipient:=app_private.resolve_class_card_email_recipient(i,(info->>'student_id')::uuid);
 missing_teacher:=jsonb_array_length(info->'teacher_names')=0;
 insert into app_private.class_card_email_jobs(institute_id,card_id,recipient_id,status,failure_code)
 values(i,c,recipient,case when recipient is not null and not missing_teacher then 'QUEUED' else 'FAILED' end,
 case when recipient is null then 'CARD_RECIPIENT_UNAVAILABLE' when missing_teacher then 'CARD_DOCUMENT_INCOMPLETE' else null end);
end $$;
revoke all on function app_private.resolve_class_card_email_recipient(uuid,uuid),app_private.capture_class_card_artifact(uuid,uuid,jsonb) from public,anon,authenticated;

create or replace function app_private.issue_class_card(target_institute_id uuid,target_obligation_id uuid)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; card app_private.class_card_tokens%rowtype; info jsonb; raw_token text; new_card_id uuid; today date; p_end date;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 info:=app_private.class_card_issuance_metadata(target_institute_id,target_obligation_id);
 p_end:=(info->>'period_end')::date;
 select (clock_timestamp() at time zone i.timezone)::date into today from public.institutes i where i.id=target_institute_id;
 select c.* into card from app_private.class_card_tokens c where c.institute_id=target_institute_id and c.obligation_id=target_obligation_id order by c.version desc limit 1;
 if found then
 return info||app_private.class_card_public_metadata(card,today,p_end)||jsonb_build_object('status','EXISTING','qr_token',null);
 end if;
 new_card_id:=gen_random_uuid();
 raw_token:=app_private.derive_class_card_token(target_institute_id,new_card_id,true);
 insert into app_private.class_card_tokens(id,institute_id,obligation_id,token_digest,issued_by_membership_id,issued_at)
 values(new_card_id,target_institute_id,target_obligation_id,app_private.class_card_token_digest(raw_token),actor,clock_timestamp()) returning * into card;
 perform app_private.capture_class_card_artifact(target_institute_id,card.id,info);
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'ISSUE_CLASS_CARD','class_card_tokens',card.id,null,
 jsonb_build_object('card_id',card.id,'obligation_id',target_obligation_id,'version',card.version));
 return info||app_private.class_card_public_metadata(card,today,p_end)||jsonb_build_object('status','CREATED','qr_token',raw_token);
end $$;

create or replace function app_private.change_class_card(target_institute_id uuid,target_card_id uuid,operation text,reason_code text)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; card app_private.class_card_tokens%rowtype; successor app_private.class_card_tokens%rowtype; info jsonb; raw_token text; new_card_id uuid; today date; p_end date; transition_time timestamptz; before_state jsonb;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 if operation is null or operation not in ('REPLACE','REVOKE') or reason_code is null
 or (operation='REPLACE' and reason_code not in ('LOST','COMPROMISED','DAMAGED','DELIVERY_FAILED'))
 or (operation='REVOKE' and reason_code not in ('LOST','COMPROMISED','ADMIN_CANCELLED')) then
 raise exception 'Invalid card lifecycle operation or reason' using errcode='22023'; end if;
 select c.* into card from app_private.class_card_tokens c where c.institute_id=target_institute_id and c.id=target_card_id;
 if not found then raise exception 'Card not found' using errcode='22023',detail='CARD_NOT_FOUND'; end if;
 select o.period_end,(clock_timestamp() at time zone i.timezone)::date into p_end,today
 from public.fee_obligations o join public.institutes i on i.id=o.institute_id where o.institute_id=target_institute_id and o.id=card.obligation_id;
 before_state:=app_private.class_card_public_metadata(card,today,p_end);
 -- Exact retries are scoped to the old card, never silently rotate its successor.
 if operation='REPLACE' and card.lifecycle_status='REPLACED' and card.close_reason=reason_code then
 select c.* into successor from app_private.class_card_tokens c where c.institute_id=target_institute_id and c.replaces_card_id=card.id;
 if not found then raise exception 'Replacement history incomplete' using errcode='55000'; end if;
 return app_private.class_card_public_metadata(successor,today,p_end)||jsonb_build_object('status','EXISTING','qr_token',null);
 end if;
 if operation='REVOKE' and card.lifecycle_status='REVOKED' and card.close_reason=reason_code then
 return before_state||jsonb_build_object('status','EXISTING','qr_token',null);
 end if;
 if app_private.class_card_status(card,today,p_end)<>'ACTIVE' then raise exception 'Card is not active' using errcode='22023',detail='CARD_NOT_ACTIVE'; end if;
 if operation='REPLACE' then
 info:=app_private.class_card_issuance_metadata(target_institute_id,card.obligation_id);
 new_card_id:=gen_random_uuid();
 raw_token:=app_private.derive_class_card_token(target_institute_id,new_card_id,true);
 end if;
 transition_time:=clock_timestamp();
 update app_private.class_card_tokens c set lifecycle_status=case when operation='REPLACE' then 'REPLACED' else 'REVOKED' end,
 closed_at=transition_time,closed_by_membership_id=actor,close_reason=reason_code
 where c.institute_id=target_institute_id and c.id=card.id returning * into card;
 update app_private.class_card_email_jobs j set status='CANCELLED',failure_code='CARD_NOT_ACTIVE',updated_at=clock_timestamp()
 where j.institute_id=target_institute_id and j.card_id=card.id and j.status in ('QUEUED','RETRY_WAIT','FAILED');
 if operation='REPLACE' then
 insert into app_private.class_card_tokens(id,institute_id,obligation_id,token_digest,issued_by_membership_id,issued_at,version,replaces_card_id)
 values(new_card_id,target_institute_id,card.obligation_id,app_private.class_card_token_digest(raw_token),actor,transition_time,card.version+1,card.id) returning * into successor;
 perform app_private.capture_class_card_artifact(target_institute_id,successor.id,info);
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'REPLACE_CLASS_CARD','class_card_tokens',card.id,before_state,
 jsonb_build_object('closed_card',app_private.class_card_public_metadata(card,today,p_end),'replacement_card',app_private.class_card_public_metadata(successor,today,p_end)));
 return info||app_private.class_card_public_metadata(successor,today,p_end)||jsonb_build_object('status','REPLACED','qr_token',raw_token);
 end if;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'REVOKE_CLASS_CARD','class_card_tokens',card.id,before_state,app_private.class_card_public_metadata(card,today,p_end));
 return app_private.class_card_public_metadata(card,today,p_end)||jsonb_build_object('status','REVOKED','qr_token',null);
end $$;


create function app_private.recover_class_card_token(target_institute_id uuid,target_card_id uuid)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare c app_private.class_card_tokens%rowtype; raw_token text; today date; p_end date;
begin
 perform app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 select x.* into c from app_private.class_card_tokens x where x.institute_id=target_institute_id and x.id=target_card_id;
 if not found then raise exception 'Card not found' using errcode='22023',detail='CARD_NOT_FOUND'; end if;
 select o.period_end,(clock_timestamp() at time zone i.timezone)::date into p_end,today from public.fee_obligations o join public.institutes i on i.id=o.institute_id where o.institute_id=target_institute_id and o.id=c.obligation_id;
 if app_private.class_card_status(c,today,p_end)<>'ACTIVE' then raise exception 'Card not active' using errcode='22023',detail='CARD_NOT_ACTIVE'; end if;
 perform app_private.class_card_issuance_metadata(target_institute_id,c.obligation_id);
 if not exists(select 1 from app_private.class_card_artifact_sources a where a.institute_id=target_institute_id and a.card_id=target_card_id) then
 raise exception 'Legacy card token cannot be recovered' using errcode='22023',detail='CARD_TOKEN_UNRECOVERABLE'; end if;
 raw_token:=app_private.derive_class_card_token(target_institute_id,target_card_id,false);
 if raw_token is null or app_private.class_card_token_digest(raw_token) is distinct from c.token_digest then
 raise exception 'Card recovery unavailable' using errcode='22023',detail='CARD_TOKEN_UNRECOVERABLE'; end if;
 return jsonb_build_object('status','RECOVERED','card_id',c.id,'qr_token',raw_token);
end $$;
create function public.recover_class_card_token(target_institute_id uuid,target_card_id uuid)
returns jsonb language sql volatile security invoker set search_path='' as $$ select app_private.recover_class_card_token(target_institute_id,target_card_id) $$;
revoke all on function app_private.recover_class_card_token(uuid,uuid),public.recover_class_card_token(uuid,uuid) from public,anon,authenticated;
grant execute on function app_private.recover_class_card_token(uuid,uuid),public.recover_class_card_token(uuid,uuid) to authenticated;
create function app_private.get_recoverable_class_card_document(target_institute_id uuid,target_card_id uuid)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare recovered jsonb; info jsonb; original jsonb;
begin
 recovered:=app_private.recover_class_card_token(target_institute_id,target_card_id);
 info:=app_private.get_class_card_document(target_institute_id,target_card_id,recovered->>'qr_token');
 select a.metadata into original from app_private.class_card_artifact_sources a where a.institute_id=target_institute_id and a.card_id=target_card_id;
 if jsonb_array_length(original->'teacher_names')>0 then info:=info||original; end if;
 return info||jsonb_build_object('qr_token',recovered->>'qr_token');
end $$;
create function public.get_recoverable_class_card_document(target_institute_id uuid,target_card_id uuid)
returns jsonb language sql volatile security invoker set search_path='' as $$ select app_private.get_recoverable_class_card_document(target_institute_id,target_card_id) $$;
revoke all on function app_private.get_recoverable_class_card_document(uuid,uuid),public.get_recoverable_class_card_document(uuid,uuid) from public,anon,authenticated;
grant execute on function app_private.get_recoverable_class_card_document(uuid,uuid),public.get_recoverable_class_card_document(uuid,uuid) to authenticated;
create function app_private.class_card_email_status_json(j app_private.class_card_email_jobs) returns jsonb
language sql stable security invoker set search_path='' as $$
 select jsonb_build_object('card_id',(j).card_id,'status',(j).status,'failure_code',(j).failure_code,'attempt_count',(j).attempt_count,'available_at',(j).available_at,'recipient_configured',(j).recipient_id is not null,'provider_mode','SIMULATION_ONLY','delivery_confirmed',false)
$$;
create function app_private.get_class_card_email_status(target_institute_id uuid,target_card_id uuid)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare j app_private.class_card_email_jobs%rowtype;
begin
 perform app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 perform app_private.lock_people_actor(target_institute_id,'NOTIFICATION_MANAGE');
 if not exists(select 1 from app_private.class_card_tokens c where c.institute_id=target_institute_id and c.id=target_card_id) then raise exception 'Card not found' using errcode='22023',detail='CARD_NOT_FOUND'; end if;
 select x.* into j from app_private.class_card_email_jobs x where x.institute_id=target_institute_id and x.card_id=target_card_id;
 if not found then return jsonb_build_object('card_id',target_card_id,'status','NOT_CONFIGURED','provider_mode','SIMULATION_ONLY','delivery_confirmed',false); end if;
 return app_private.class_card_email_status_json(j);
end $$;
create function public.get_class_card_email_status(target_institute_id uuid,target_card_id uuid)
returns jsonb language sql volatile security invoker set search_path='' as $$ select app_private.get_class_card_email_status(target_institute_id,target_card_id) $$;
create function app_private.request_class_card_email(target_institute_id uuid,target_card_id uuid,target_request_id uuid)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; info jsonb; rec uuid; j app_private.class_card_email_jobs%rowtype; prior jsonb;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 perform app_private.lock_people_actor(target_institute_id,'NOTIFICATION_MANAGE');
 if target_request_id is null then raise exception 'Request ID required' using errcode='22023'; end if;
 info:=app_private.get_recoverable_class_card_document(target_institute_id,target_card_id);
 rec:=app_private.resolve_class_card_email_recipient(target_institute_id,(info->>'student_id')::uuid);
 if rec is null then raise exception 'Permitted email recipient required' using errcode='22023',detail='CARD_RECIPIENT_UNAVAILABLE'; end if;
 select a.after_data into prior from public.audit_events a where a.institute_id=target_institute_id and a.action='CLASS_CARD_EMAIL_REQUESTED' and a.after_data->>'request_id'=target_request_id::text limit 1;
 if found then
 if prior->>'card_id'<>target_card_id::text or prior->>'recipient_id'<>rec::text or prior->>'actor_membership_id'<>actor::text then raise exception 'Email request conflict' using errcode='22023'; end if;
 return app_private.get_class_card_email_status(target_institute_id,target_card_id);
 end if;
 select x.* into j from app_private.class_card_email_jobs x where x.institute_id=target_institute_id and x.card_id=target_card_id;
 if not found then raise exception 'Card email job not found' using errcode='22023',detail='CARD_TOKEN_UNRECOVERABLE'; end if;
 if j.status in ('CANCELLED','SIMULATED_SENT') or j.attempt_count>=3 then raise exception 'Email request closed' using errcode='22023',detail='CARD_EMAIL_REQUEST_CLOSED'; end if;
 if j.status in ('QUEUED','RETRY_WAIT') and j.recipient_id is distinct from rec then raise exception 'Queued recipient changed' using errcode='22023',detail='CARD_EMAIL_RECIPIENT_CHANGED'; end if;
 if j.status='FAILED' then
 update app_private.class_card_email_jobs x set recipient_id=rec,status='QUEUED',failure_code=null,available_at=clock_timestamp(),updated_at=clock_timestamp()
 where x.institute_id=target_institute_id and x.card_id=target_card_id returning * into j;
 end if;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'CLASS_CARD_EMAIL_REQUESTED','class_card_tokens',target_card_id,null,jsonb_build_object('request_id',target_request_id,'card_id',target_card_id,'recipient_id',rec,'actor_membership_id',actor,'delivery_confirmed',false));
 return app_private.class_card_email_status_json(j);
end $$;
create function public.request_class_card_email(target_institute_id uuid,target_card_id uuid,target_request_id uuid)
returns jsonb language sql volatile security invoker set search_path='' as $$ select app_private.request_class_card_email(target_institute_id,target_card_id,target_request_id) $$;
revoke all on function app_private.class_card_email_status_json(app_private.class_card_email_jobs),app_private.get_class_card_email_status(uuid,uuid),public.get_class_card_email_status(uuid,uuid),app_private.request_class_card_email(uuid,uuid,uuid),public.request_class_card_email(uuid,uuid,uuid) from public,anon,authenticated;
grant execute on function app_private.get_class_card_email_status(uuid,uuid),public.get_class_card_email_status(uuid,uuid),app_private.request_class_card_email(uuid,uuid,uuid),public.request_class_card_email(uuid,uuid,uuid) to authenticated;
-- Privileged simulation, deliberately not scheduled or executable by clients.
create function app_private.simulate_class_card_email(target_institute_id uuid,target_card_id uuid,transient_failure boolean)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; j app_private.class_card_email_jobs%rowtype; info jsonb; rec uuid; problem text; n integer;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'NOTIFICATION_MANAGE');
 perform app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 select x.* into j from app_private.class_card_email_jobs x where x.institute_id=target_institute_id and x.card_id=target_card_id;
 if not found then raise exception 'Card job not found' using errcode='22023'; end if;
 if transient_failure is null then raise exception 'Simulation outcome required' using errcode='22023'; end if;
 if j.status not in ('QUEUED','RETRY_WAIT') or j.available_at>clock_timestamp() then return app_private.class_card_email_status_json(j); end if;
 begin
 info:=app_private.get_recoverable_class_card_document(target_institute_id,target_card_id);
 rec:=app_private.resolve_class_card_email_recipient(target_institute_id,(info->>'student_id')::uuid);
 if rec is null or rec is distinct from j.recipient_id then problem:='CARD_EMAIL_RECIPIENT_CHANGED'; end if;
 exception when invalid_parameter_value then
 get stacked diagnostics problem=pg_exception_detail;
 problem:=coalesce(nullif(problem,''),'CARD_DOCUMENT_UNAVAILABLE');
 end;
 if problem is not null then
 update app_private.class_card_email_jobs x set status='FAILED',failure_code=problem,updated_at=clock_timestamp() where x.institute_id=target_institute_id and x.card_id=target_card_id returning * into j;
 else
 n:=j.attempt_count+1;
 update app_private.class_card_email_jobs x set attempt_count=n,status=case when not transient_failure then 'SIMULATED_SENT' when n<3 then 'RETRY_WAIT' else 'FAILED' end,
 failure_code=case when transient_failure and n<3 then 'SIMULATED_TRANSIENT' when transient_failure then 'SIMULATED_RETRY_EXHAUSTED' else null end,
 available_at=clock_timestamp()+make_interval(secs=>(60*power(2,n-1))::double precision),updated_at=clock_timestamp()
 where x.institute_id=target_institute_id and x.card_id=target_card_id returning * into j;
 end if;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'CLASS_CARD_EMAIL_SIMULATED','class_card_tokens',target_card_id,null,app_private.class_card_email_status_json(j));
 return app_private.class_card_email_status_json(j);
end $$;
revoke all on function app_private.simulate_class_card_email(uuid,uuid,boolean) from public,anon,authenticated;

-- PAY-05.1: capture one payment confirmation intent with each newly committed receipt.
-- No external delivery, historic replay, provider activation or response shape change.
create or replace function app_private.record_cash_payment(target_institute_id uuid,target_student_id uuid,obligation_ids uuid[],request_id uuid,confirmed_amount numeric,payment_reference text default null)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare
 actor uuid; ids uuid[]; prior_ids uuid[]; n integer; total numeric;
 ref text; tx public.payment_transactions%rowtype; items jsonb; result_status text; card_obligation uuid; card_detail text;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 if target_student_id is null or request_id is null or obligation_ids is null
 or array_ndims(obligation_ids) is distinct from 1 or cardinality(obligation_ids) not between 1 and 50 then
   raise exception 'Select 1 to 50 distinct obligations and a request UUID' using errcode='22023',detail='INVALID_PAYMENT_SELECTION';
 end if;
 if array_position(obligation_ids,null) is not null then raise exception 'Null obligation selection' using errcode='22023',detail='INVALID_PAYMENT_SELECTION'; end if;
 select array_agg(distinct x.id order by x.id),count(*)::integer into ids,n from unnest(obligation_ids) x(id);
 if cardinality(ids)<>n then raise exception 'Duplicate obligation selection' using errcode='22023',detail='INVALID_PAYMENT_SELECTION'; end if;
 if confirmed_amount is null or confirmed_amount<=0 or confirmed_amount>999999999999.99 or confirmed_amount<>round(confirmed_amount,2) then
   raise exception 'Invalid confirmed cash amount' using errcode='22023',detail='INVALID_CASH_AMOUNT';
 end if;
 if payment_reference is not null and (length(payment_reference)>120 or payment_reference ~ '[[:cntrl:]]') then
   raise exception 'Invalid payment reference' using errcode='22023';
 end if;
 ref:=nullif(btrim(payment_reference),'');
 -- Institute lock serializes supported writers. Check request replay before
 -- checking whether the obligations are already settled by this transaction.
 perform 1 from public.students s where s.institute_id=target_institute_id and s.id=target_student_id;
 if not found then raise exception 'Student not found' using errcode='22023'; end if;
 select t.* into tx from public.payment_transactions t where t.institute_id=target_institute_id and t.idempotency_key=request_id;
 if found then
   select array_agg(a.obligation_id order by a.obligation_id) into prior_ids from public.payment_allocations a where a.institute_id=target_institute_id and a.transaction_id=tx.id;
   if tx.student_id is distinct from target_student_id or tx.collected_by_membership_id is distinct from actor
   or tx.amount is distinct from confirmed_amount or tx.external_reference is distinct from ref or prior_ids is distinct from ids then
     raise exception 'Request key already used for a different payment' using errcode='22023',detail='PAYMENT_REQUEST_CONFLICT';
   end if;
   result_status:='EXISTING';
 else
   total:=(app_private.validate_cash_selection(target_institute_id,target_student_id,ids)->>'total_amount')::numeric;
   if total<>confirmed_amount then raise exception 'Cash amount must equal the selected full obligations' using errcode='22023',detail='PAYMENT_AMOUNT_MISMATCH'; end if;
   insert into public.payment_transactions(institute_id,student_id,collected_by_membership_id,idempotency_key,amount,external_reference)
   values(target_institute_id,target_student_id,actor,request_id,total,ref) returning * into tx;
   insert into public.payment_allocations(institute_id,student_id,transaction_id,obligation_id,amount)
   select target_institute_id,target_student_id,tx.id,o.id,o.amount from public.fee_obligations o
   where o.institute_id=target_institute_id and o.student_id=target_student_id and o.id=any(ids) order by o.id;
   result_status:='CREATED';
 end if;
 select coalesce(jsonb_agg(to_jsonb(a) order by a.obligation_id),'[]'::jsonb) into items
 from public.payment_allocations a where a.institute_id=target_institute_id and a.transaction_id=tx.id;
 if result_status='CREATED' then
   insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
   values(target_institute_id,actor,'RECORD_CASH_PAYMENT','payment_transactions',tx.id,null,jsonb_build_object('transaction',to_jsonb(tx),'allocations',items));
   -- Existing MSG capture records expected recipient/render failures as failed intents.
   -- No provider I/O; worker can see this intent only after the payment commits.
   -- Unexpected storage errors roll back the source transaction, never silently lose intent.
   perform app_private.capture_notification_event(target_institute_id,'PAYMENT_CONFIRMED',tx.id);
   foreach card_obligation in array ids loop
     begin
       perform app_private.issue_class_card(target_institute_id,card_obligation);
     exception when invalid_parameter_value then
       get stacked diagnostics card_detail=pg_exception_detail;
       if card_detail is distinct from 'CARD_COVERAGE_INACTIVE' then raise; end if;
     end;
   end loop;
 end if;
 return jsonb_build_object('status',result_status,'transaction',to_jsonb(tx),'allocations',items);
end $$;
revoke all on function app_private.record_cash_payment(uuid,uuid,uuid[],uuid,numeric,text) from public,anon,authenticated;
grant execute on function app_private.record_cash_payment(uuid,uuid,uuid[],uuid,numeric,text) to authenticated;
