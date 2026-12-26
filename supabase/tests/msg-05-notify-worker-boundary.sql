-- Run after msg-05-live-dispatch-fence.sql in the same psql session on
-- disposable msg05_ci only. No hosted data, credentials, login or network.
do $$
declare f jsonb:=current_setting('msg05.fixture')::jsonb; i uuid:=(f->>'i')::uuid;
 c uuid:=(f->>'c')::uuid; sid uuid; did uuid; p jsonb; day date:=(f->>'d')::date+6;
begin
 if current_database()<>'msg05_ci' or session_user<>'postgres' then raise exception 'Disposable CI only'; end if;
 if not exists(select 1 from pg_roles where rolname='notify_lk_worker' and not rolcanlogin and not rolsuper and not rolbypassrls and not rolinherit and not rolcreaterole and not rolcreatedb and not rolreplication) then raise exception 'Worker role unsafe'; end if;
 if exists(select 1 from pg_auth_members m join pg_roles r on r.oid=m.roleid where r.rolname='notify_lk_worker')
 or exists(select 1 from pg_auth_members m join pg_roles r on r.oid=m.member where r.rolname='notify_lk_worker') then raise exception 'Unexpected role memberships'; end if;
 if has_function_privilege('authenticated','app_private.notify_lk_worker_claim(uuid,uuid,text)','EXECUTE')
 or has_function_privilege('anon','app_private.notify_lk_worker_record(uuid,uuid,text,text)','EXECUTE')
 or has_function_privilege('notify_lk_worker','app_private.configure_notify_lk_test(uuid,text,integer)','EXECUTE')
 or has_function_privilege('notify_lk_worker','app_private.claim_notify_lk_test_delivery(uuid,uuid)','EXECUTE')
 or has_function_privilege('notify_lk_worker','app_private.record_notify_lk_test_outcome(uuid,uuid,text)','EXECUTE')
 or has_table_privilege('notify_lk_worker','app_private.notification_deliveries','SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
 or has_table_privilege('notify_lk_worker','app_private.notification_live_test_config','SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
 or has_table_privilege('notify_lk_worker','app_private.notification_live_outcomes','SELECT,INSERT,UPDATE,DELETE,TRUNCATE') then raise exception 'Worker grants too broad'; end if;
 begin perform app_private.notify_lk_worker_claim(i,gen_random_uuid(),'+94700000001'); raise exception 'Non-worker session accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',f->>'u',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',f->>'u','role','authenticated','session_id',f->>'us','is_anonymous',false)::text,true);
 p:=public.class_operation(i,'CREATE_SESSION',jsonb_build_object('class_id',c,'starts_at',day::text||'T10:00:00+05:30','ends_at',day::text||'T11:00:00+05:30','venue_name','Synthetic Hall'));
 sid:=(p->>'id')::uuid;
 perform public.class_operation(i,'CANCEL_SESSION',jsonb_build_object('class_id',c,'session_id',sid,'reason','Worker boundary fixture'));
 select x.id into strict did from app_private.notification_deliveries x join app_private.notification_events e on e.id=x.event_id
 join public.session_change_history h on h.id=e.source_id where x.institute_id=i and x.student_id=(f->>'s1')::uuid and h.session_id=sid and x.initial_status='QUEUED';
 perform set_config('msg05.worker_delivery',did::text,false);
end $$;
-- Actual session identity is necessary; SET ROLE alone is not enough.
set role notify_lk_worker;
do $$ begin
 begin perform app_private.notify_lk_worker_claim(gen_random_uuid(),gen_random_uuid(),'+94700000001'); raise exception 'SET ROLE bypass'; exception when insufficient_privilege then null; end;
end $$;
reset role;
set session authorization notify_lk_worker;
do $$
declare f jsonb:=current_setting('msg05.fixture')::jsonb; i uuid:=(f->>'i')::uuid;
 did uuid:=current_setting('msg05.worker_delivery')::uuid; aid uuid; p jsonb;
begin
 if app_private.notify_lk_worker_claim((f->>'ib')::uuid,did,'+94700000001')->>'status' is distinct from 'NOT_AUTHORIZED'
 or app_private.notify_lk_worker_claim(i,did,'+94700000002')->>'status' is distinct from 'NOT_AUTHORIZED' then raise exception 'Worker scope not enforced'; end if;
 p:=app_private.notify_lk_worker_claim(i,did,'+94700000001');
 if p->>'status' is distinct from 'STARTED' or p->'may_send' is distinct from 'true'::jsonb then raise exception 'Worker claim failed'; end if;
 aid:=(p->>'attempt_id')::uuid;
 p:=app_private.notify_lk_worker_claim(i,did,'+94700000001');
 if p->'may_send' is distinct from 'false'::jsonb or p?'destination' or p?'message_body' then raise exception 'Worker replay exposed payload'; end if;
 perform set_config('msg05.worker_attempt',aid::text,false);
end $$;
-- Fresh claim committed before handoff check.
do $$
declare f jsonb:=current_setting('msg05.fixture')::jsonb; i uuid:=(f->>'i')::uuid; aid uuid:=current_setting('msg05.worker_attempt')::uuid;
begin
 if app_private.notify_lk_worker_check(i,aid,'+94700000001') is distinct from true
 or app_private.notify_lk_worker_check(i,aid,'+94700000002') is distinct from false
 or app_private.notify_lk_worker_check((f->>'ib')::uuid,aid,'+94700000001') is distinct from false then raise exception 'Worker handoff recheck mismatch'; end if;
end $$;
reset session authorization;
-- Revoke consent after claim: no network is ever performed in this fixture.
update public.student_notification_recipients set active=false,permission_status='REVOKED',updated_at=clock_timestamp()
 where institute_id=(current_setting('msg05.fixture')::jsonb->>'i')::uuid and student_id=(current_setting('msg05.fixture')::jsonb->>'s1')::uuid and purpose='CLASS_CHANGE';
set session authorization notify_lk_worker;
do $$
declare i uuid:=(current_setting('msg05.fixture')::jsonb->>'i')::uuid; aid uuid:=current_setting('msg05.worker_attempt')::uuid; p jsonb;
begin
 if app_private.notify_lk_worker_check(i,aid,'+94700000001') is distinct from false then raise exception 'Revoked consent authorized'; end if;
 if app_private.notify_lk_worker_record(i,aid,'+94700000002','ACCEPTED')->>'status' is distinct from 'ATTEMPT_NOT_FOUND' then raise exception 'Wrong outcome scope accepted'; end if;
 p:=app_private.notify_lk_worker_record(i,aid,'+94700000001','NOT_ATTEMPTED');
 if p->>'status' is distinct from 'RECORDED' or p->'created' is distinct from 'true'::jsonb then raise exception 'Worker record failed'; end if;
 if app_private.notify_lk_worker_record(i,aid,'+94700000001','NOT_ATTEMPTED')->'created' is distinct from 'false'::jsonb then raise exception 'Worker outcome replay failed'; end if;
 if app_private.notify_lk_worker_check(i,aid,'+94700000001') is distinct from false then raise exception 'Recorded attempt authorized'; end if;
end $$;
reset session authorization;
do $$
begin
 if not exists(select 1 from app_private.notification_delivery_state where delivery_id=current_setting('msg05.worker_delivery')::uuid and delivery_status='FAILED' and failure_code='LIVE_NOT_ATTEMPTED') then raise exception 'Worker state projection mismatch'; end if;
end $$;
select 'PASS: dedicated session identity, restricted grants, committed claim, handoff revalidation and outcome evidence' as result;
