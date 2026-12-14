-- CARD-02.3: retained card versions and constrained terminal transitions.
-- Expiry is calculated in institute local time, not a scheduled mutation.
alter table app_private.class_card_tokens
 drop constraint class_card_tokens_institute_id_obligation_id_key,
 add column version integer not null default 1 check(version>=1),
 add column replaces_card_id uuid,
 add column lifecycle_status text not null default 'ACTIVE' check(lifecycle_status in ('ACTIVE','REPLACED','REVOKED')),
 add column closed_at timestamptz,
 add column closed_by_membership_id uuid,
 add column close_reason text,
 add constraint card_token_version_key unique(institute_id,obligation_id,version),
 add constraint card_token_obligation_id_key unique(institute_id,obligation_id,id),
 add constraint card_token_replaces_key unique(institute_id,replaces_card_id),
 add constraint card_token_predecessor_fk foreign key(institute_id,obligation_id,replaces_card_id)
 references app_private.class_card_tokens(institute_id,obligation_id,id) on delete restrict,
 add constraint card_token_closer_fk foreign key(institute_id,closed_by_membership_id)
 references public.institute_memberships(institute_id,id) on delete restrict,
 add constraint card_token_version_shape check((version=1 and replaces_card_id is null) or (version>1 and replaces_card_id is not null and replaces_card_id<>id)),
 add constraint card_token_closure_shape check(
 (lifecycle_status='ACTIVE' and closed_at is null and closed_by_membership_id is null and close_reason is null)
 or (lifecycle_status in ('REPLACED','REVOKED') and closed_at is not null and isfinite(closed_at) and closed_at>=issued_at and closed_by_membership_id is not null and close_reason is not null and close_reason in ('LOST','COMPROMISED','DAMAGED','DELIVERY_FAILED','ADMIN_CANCELLED')));
create unique index card_token_one_open_version on app_private.class_card_tokens(institute_id,obligation_id) where lifecycle_status='ACTIVE';

create or replace function app_private.reject_class_card_token_change() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
 if tg_op<>'UPDATE' then raise exception 'Card token records cannot be removed' using errcode='55000'; end if;
 if old.lifecycle_status<>'ACTIVE' or new.lifecycle_status not in ('REPLACED','REVOKED')
 or (new.id,new.institute_id,new.obligation_id,new.token_digest,new.issued_by_membership_id,new.issued_at,new.version,new.replaces_card_id)
 is distinct from (old.id,old.institute_id,old.obligation_id,old.token_digest,old.issued_by_membership_id,old.issued_at,old.version,old.replaces_card_id) then
 raise exception 'Only a terminal card transition is allowed' using errcode='55000'; end if;
 return new;
end $$;
revoke all on function app_private.reject_class_card_token_change() from public,anon,authenticated;
create function app_private.guard_card_version_insert() returns trigger
language plpgsql security invoker set search_path='' as $$
declare prior app_private.class_card_tokens%rowtype;
begin
 perform 1 from public.institutes i where i.id=new.institute_id and i.status='ACTIVE' for update;
 if not found then raise exception 'Active institute required' using errcode='42501'; end if;
 if new.lifecycle_status<>'ACTIVE' then raise exception 'New card must be active' using errcode='23514'; end if;
 if new.replaces_card_id is not null then
 select c.* into prior from app_private.class_card_tokens c where c.institute_id=new.institute_id and c.obligation_id=new.obligation_id and c.id=new.replaces_card_id;
 if not found or prior.lifecycle_status<>'REPLACED' or new.version<>prior.version+1
 or new.issued_at<prior.closed_at or new.issued_by_membership_id<>prior.closed_by_membership_id then
 raise exception 'Invalid card predecessor' using errcode='23514'; end if;
 end if;
 return new;
end $$;
revoke all on function app_private.guard_card_version_insert() from public,anon,authenticated;
create trigger guard_card_version_insert before insert on app_private.class_card_tokens for each row execute function app_private.guard_card_version_insert();
create function app_private.assert_card_replacement() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 if new.lifecycle_status='REPLACED' and not exists(select 1 from app_private.class_card_tokens c
 where c.institute_id=new.institute_id and c.obligation_id=new.obligation_id and c.replaces_card_id=new.id and c.version=new.version+1) then
 raise exception 'Replacement must have a successor' using errcode='23514'; end if;
 return null;
end $$;
revoke all on function app_private.assert_card_replacement() from public,anon,authenticated;
create constraint trigger assert_card_replacement after update on app_private.class_card_tokens deferrable initially deferred for each row execute function app_private.assert_card_replacement();

-- Shared issuance eligibility and safe display data, called only under institute lock.
create function app_private.class_card_issuance_metadata(target_institute_id uuid,target_obligation_id uuid)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare o public.fee_obligations%rowtype; student public.students%rowtype; cls public.classes%rowtype;
 local_today date; coverage_day date; completion_time timestamptz; tz text; names jsonb;
begin
 select x.* into o from public.fee_obligations x where x.institute_id=target_institute_id and x.id=target_obligation_id;
 if not found then raise exception 'Fee obligation not found' using errcode='22023',detail='CARD_OBLIGATION_NOT_FOUND'; end if;
 select t.collected_at into completion_time from public.payment_allocations a
 join public.payment_transactions t on t.institute_id=a.institute_id and t.student_id=a.student_id and t.id=a.transaction_id
 where a.institute_id=target_institute_id and a.obligation_id=o.id and a.student_id=o.student_id and a.amount=o.amount and o.amount>0;
 if not found then raise exception 'Full positive settlement required' using errcode='22023',detail='CARD_PAYMENT_REQUIRED'; end if;
 select i.timezone into tz from public.institutes i where i.id=target_institute_id;
 local_today:=(clock_timestamp() at time zone tz)::date;
 select s.* into student from public.students s where s.institute_id=target_institute_id and s.id=o.student_id;
 select c.* into cls from public.classes c where c.institute_id=target_institute_id and c.id=o.class_id;
 if not student.active or cls.archived_at is not null or o.period_end<=local_today then
   raise exception 'Card coverage is no longer eligible' using errcode='22023',detail='CARD_COVERAGE_INACTIVE';
 end if;
 -- Require at least one remaining fee-covered date with live date-effective
 -- enrolment. Do not infer entitlement from status alone or from payment alone.
 select min(d.day) into coverage_day from unnest(o.eligible_dates) d(day)
 where d.day>=local_today and exists(
   select 1 from public.enrolments e where e.institute_id=target_institute_id
     and e.student_id=o.student_id and e.class_id=o.class_id
     and e.start_date<=d.day and (e.end_date is null or e.end_date>d.day));
 if coverage_day is null then raise exception 'No remaining covered enrolment date' using errcode='22023',detail='CARD_COVERAGE_INACTIVE'; end if;
 -- Names reflect effective assignment on first remaining covered date.
 -- No contact fields, no teacher directory permission expansion.
 select coalesce(jsonb_agg(n.full_name order by n.full_name,n.id),'[]'::jsonb) into names
 from (select distinct t.id,t.full_name from public.class_teacher_assignments a
 join public.teachers t on t.institute_id=a.institute_id and t.id=a.teacher_id
 where a.institute_id=target_institute_id and a.class_id=o.class_id
   and a.effective_from<=coverage_day and (a.effective_to is null or a.effective_to>coverage_day) and t.active) n;

 return jsonb_build_object('obligation_id',o.id,'student_id',o.student_id,
 'student_code',student.student_code,'student_name',student.full_name,'class_id',o.class_id,'class_name',cls.name,
 'teacher_names',names,'teacher_assignment_date',coverage_day,'payment_completion_at',completion_time,
 'payment_completion_date',(completion_time at time zone tz)::date,'period_start',o.period_start,'period_end',o.period_end);
end $$;
revoke all on function app_private.class_card_issuance_metadata(uuid,uuid) from public,anon,authenticated;

-- Shared effective lifecycle state for future scan validation. ACTIVE describes
-- lifecycle only; scan must still check selected session/date and enrolment.
create function app_private.class_card_status(card app_private.class_card_tokens,local_today date,period_end date)
returns text language sql immutable security invoker set search_path='' as $$
 select case when (card).lifecycle_status<>'ACTIVE' then (card).lifecycle_status
 when local_today>=period_end then 'EXPIRED' else 'ACTIVE' end
$$;
revoke all on function app_private.class_card_status(app_private.class_card_tokens,date,date) from public,anon,authenticated;
create function app_private.class_card_public_metadata(card app_private.class_card_tokens,local_today date,period_end date)
returns jsonb language sql immutable security invoker set search_path='' as $$
 select jsonb_build_object('card_id',(card).id,'obligation_id',(card).obligation_id,'version',(card).version,
 'replaces_card_id',(card).replaces_card_id,'card_status',app_private.class_card_status(card,local_today,period_end),
 'issued_at',(card).issued_at,'closed_at',(card).closed_at,'close_reason',(card).close_reason)
$$;
revoke all on function app_private.class_card_public_metadata(app_private.class_card_tokens,date,date) from public,anon,authenticated;

create or replace function app_private.issue_class_card(target_institute_id uuid,target_obligation_id uuid)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; card app_private.class_card_tokens%rowtype; info jsonb; raw_token text; today date; p_end date;
begin
 actor:=app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 info:=app_private.class_card_issuance_metadata(target_institute_id,target_obligation_id);
 p_end:=(info->>'period_end')::date;
 select (clock_timestamp() at time zone i.timezone)::date into today from public.institutes i where i.id=target_institute_id;
 select c.* into card from app_private.class_card_tokens c where c.institute_id=target_institute_id and c.obligation_id=target_obligation_id order by c.version desc limit 1;
 if found then
 return info||app_private.class_card_public_metadata(card,today,p_end)||jsonb_build_object('status','EXISTING','qr_token',null);
 end if;
 raw_token:=app_private.generate_class_card_token();
 insert into app_private.class_card_tokens(institute_id,obligation_id,token_digest,issued_by_membership_id,issued_at)
 values(target_institute_id,target_obligation_id,app_private.class_card_token_digest(raw_token),actor,clock_timestamp()) returning * into card;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'ISSUE_CLASS_CARD','class_card_tokens',card.id,null,
 jsonb_build_object('card_id',card.id,'obligation_id',target_obligation_id,'version',card.version));
 return info||app_private.class_card_public_metadata(card,today,p_end)||jsonb_build_object('status','CREATED','qr_token',raw_token);
end $$;

create function app_private.change_class_card(target_institute_id uuid,target_card_id uuid,operation text,reason_code text)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare actor uuid; card app_private.class_card_tokens%rowtype; successor app_private.class_card_tokens%rowtype; info jsonb; raw_token text; today date; p_end date; transition_time timestamptz; before_state jsonb;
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
 raw_token:=app_private.generate_class_card_token();
 end if;
 transition_time:=clock_timestamp();
 update app_private.class_card_tokens c set lifecycle_status=case when operation='REPLACE' then 'REPLACED' else 'REVOKED' end,
 closed_at=transition_time,closed_by_membership_id=actor,close_reason=reason_code
 where c.institute_id=target_institute_id and c.id=card.id returning * into card;
 if operation='REPLACE' then
 insert into app_private.class_card_tokens(institute_id,obligation_id,token_digest,issued_by_membership_id,issued_at,version,replaces_card_id)
 values(target_institute_id,card.obligation_id,app_private.class_card_token_digest(raw_token),actor,transition_time,card.version+1,card.id) returning * into successor;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'REPLACE_CLASS_CARD','class_card_tokens',card.id,before_state,
 jsonb_build_object('closed_card',app_private.class_card_public_metadata(card,today,p_end),'replacement_card',app_private.class_card_public_metadata(successor,today,p_end)));
 return info||app_private.class_card_public_metadata(successor,today,p_end)||jsonb_build_object('status','REPLACED','qr_token',raw_token);
 end if;
 insert into public.audit_events(institute_id,actor_membership_id,action,entity_type,entity_id,before_data,after_data)
 values(target_institute_id,actor,'REVOKE_CLASS_CARD','class_card_tokens',card.id,before_state,app_private.class_card_public_metadata(card,today,p_end));
 return app_private.class_card_public_metadata(card,today,p_end)||jsonb_build_object('status','REVOKED','qr_token',null);
end $$;

create function app_private.get_class_card_history(target_institute_id uuid,target_obligation_id uuid,before_version integer default null,page_size integer default 50)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare today date; p_end date; result jsonb;
begin
 perform app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 if page_size is null or page_size not between 1 and 100 or (before_version is not null and before_version<1) then raise exception 'Invalid card history page' using errcode='22023'; end if;
 select o.period_end,(clock_timestamp() at time zone i.timezone)::date into p_end,today
 from public.fee_obligations o join public.institutes i on i.id=o.institute_id where o.institute_id=target_institute_id and o.id=target_obligation_id;
 if not found then raise exception 'Fee obligation not found' using errcode='22023',detail='CARD_OBLIGATION_NOT_FOUND'; end if;
 with windowed as (select c.* from app_private.class_card_tokens c where c.institute_id=target_institute_id and c.obligation_id=target_obligation_id
 and (before_version is null or c.version<before_version) order by c.version desc limit page_size+1),
 page as (select * from windowed order by version desc limit page_size)
 select jsonb_build_object('obligation_id',target_obligation_id,'period_end',p_end,'as_of_date',today,
 'items',coalesce((select jsonb_agg(app_private.class_card_public_metadata(q.p,today,p_end) order by (q.p).version desc) from (select row(w.*)::app_private.class_card_tokens as p from page w) q),'[]'::jsonb),
 'has_more',(select count(*)>page_size from windowed),'next_before_version',case when (select count(*)>page_size from windowed) then (select min(version) from page) else null end) into result;
 return result;
end $$;

create function public.change_class_card(target_institute_id uuid,target_card_id uuid,operation text,reason_code text)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.change_class_card(target_institute_id,target_card_id,operation,reason_code)
$$;
create function public.get_class_card_history(target_institute_id uuid,target_obligation_id uuid,before_version integer default null,page_size integer default 50)
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.get_class_card_history(target_institute_id,target_obligation_id,before_version,page_size)
$$;
revoke all on function app_private.issue_class_card(uuid,uuid),public.issue_class_card(uuid,uuid),app_private.change_class_card(uuid,uuid,text,text),public.change_class_card(uuid,uuid,text,text),app_private.get_class_card_history(uuid,uuid,integer,integer),public.get_class_card_history(uuid,uuid,integer,integer) from public,anon,authenticated;
-- Authorized development integration only; release UI remains gated by CARD-02.4/CARD-03 and delivery.
grant execute on function app_private.issue_class_card(uuid,uuid),public.issue_class_card(uuid,uuid),app_private.change_class_card(uuid,uuid,text,text),public.change_class_card(uuid,uuid,text,text),app_private.get_class_card_history(uuid,uuid,integer,integer),public.get_class_card_history(uuid,uuid,integer,integer) to authenticated;
