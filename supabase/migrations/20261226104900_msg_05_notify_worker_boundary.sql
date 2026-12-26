-- MSG-05.3a: machine-only boundary for the Notify.lk test worker.
-- No login credential, role membership, public RPC, scheduler or activation.
-- Fail rather than silently reuse an existing role with unknown privileges.
create role notify_lk_worker nologin noinherit nosuperuser nocreatedb nocreaterole noreplication nobypassrls;
grant usage on schema app_private to notify_lk_worker;

-- SECURITY DEFINER is deliberately restricted to a dedicated authenticated
-- PostgreSQL login (session_user, not a mutable JWT or SET ROLE). It is not
-- a human auth.uid() endpoint. No grant to public, client roles or service_role.
-- Exact inputs, static SQL, empty search_path, existing tenant/recipient fences.
create function app_private.notify_lk_worker_claim(i uuid,did uuid,approved_destination text)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
begin
 if session_user<>'notify_lk_worker' then raise exception 'Worker login required' using errcode='42501'; end if;
 if i is null or did is null or approved_destination is null or approved_destination !~ '^\+947[0-9]{8}$' then
  raise exception 'Invalid worker scope' using errcode='22023'; end if;
 perform 1 from public.institutes x where x.id=i and x.status='ACTIVE' for update;
 if not found or not exists(select 1 from app_private.notification_live_test_config c
  where c.institute_id=i and c.disabled_at is null and c.destination=approved_destination and c.sender_id='NotifyDEMO') then
  return jsonb_build_object('status','NOT_AUTHORIZED','may_send',false);
 end if;
 return app_private.claim_notify_lk_test_delivery(i,did);
end $$;

-- One final read-only authorization check (under institute lock) immediately
-- before network I/O. Does not release payload or authorize replay. Runtime
-- must already possess a fresh, acknowledged committed claim. An operator
-- disable/consent change AFTER this check cannot retract an in-flight send.
create function app_private.notify_lk_worker_check(i uuid,aid uuid,approved_destination text)
returns boolean language plpgsql volatile security definer set search_path='' as $$
declare did uuid;
begin
 if session_user<>'notify_lk_worker' then raise exception 'Worker login required' using errcode='42501'; end if;
 if i is null or aid is null or approved_destination is null or approved_destination !~ '^\+947[0-9]{8}$' then return false; end if;
 perform 1 from public.institutes x where x.id=i and x.status='ACTIVE' for update;
 if not found then return false; end if;
 select a.delivery_id into did
 from app_private.notification_dispatch_attempts a
 join app_private.notification_deliveries d on d.institute_id=a.institute_id and d.id=a.delivery_id
 join app_private.notification_live_test_config c on c.institute_id=a.institute_id
 where a.institute_id=i and a.id=aid and a.dispatch_mode='NOTIFY_LK'
 and a.outcome_deadline>clock_timestamp() and c.disabled_at is null
 and c.sender_id='NotifyDEMO' and c.destination=approved_destination and d.destination=approved_destination
 and not exists(select 1 from app_private.notification_live_outcomes o where o.institute_id=i and o.attempt_id=aid);
 if did is null then return false; end if;
 return app_private.notification_reservation_failure(i,did) is null;
end $$;

-- Evidence can be recorded after disable/suspension. Restrict to the same
-- immutable configured destination and exact live attempt, no arbitrary data.
create function app_private.notify_lk_worker_record(i uuid,aid uuid,approved_destination text,target_outcome text)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
begin
 if session_user<>'notify_lk_worker' then raise exception 'Worker login required' using errcode='42501'; end if;
 if i is null or aid is null or approved_destination is null or approved_destination !~ '^\+947[0-9]{8}$'
 or target_outcome is null or target_outcome not in ('ACCEPTED','UNKNOWN','NOT_ATTEMPTED') then
  raise exception 'Invalid worker outcome' using errcode='22023'; end if;
 perform 1 from public.institutes x where x.id=i for update;
 if not found or not exists(select 1 from app_private.notification_dispatch_attempts a
 join app_private.notification_deliveries d on d.institute_id=a.institute_id and d.id=a.delivery_id
 join app_private.notification_live_test_config c on c.institute_id=a.institute_id
 where a.institute_id=i and a.id=aid and a.dispatch_mode='NOTIFY_LK'
 and c.destination=approved_destination and d.destination=approved_destination) then
  return jsonb_build_object('status','ATTEMPT_NOT_FOUND','created',false);
 end if;
 return app_private.record_notify_lk_test_outcome(i,aid,target_outcome);
end $$;

revoke all on function app_private.notify_lk_worker_claim(uuid,uuid,text),app_private.notify_lk_worker_check(uuid,uuid,text),app_private.notify_lk_worker_record(uuid,uuid,text,text) from public,anon,authenticated;
do $$
begin
 if exists(select 1 from pg_roles where rolname='service_role') then
  execute 'revoke all on function app_private.notify_lk_worker_claim(uuid,uuid,text),app_private.notify_lk_worker_check(uuid,uuid,text),app_private.notify_lk_worker_record(uuid,uuid,text,text) from service_role';
 end if;
end $$;
grant execute on function app_private.notify_lk_worker_claim(uuid,uuid,text),app_private.notify_lk_worker_check(uuid,uuid,text),app_private.notify_lk_worker_record(uuid,uuid,text,text) to notify_lk_worker;
