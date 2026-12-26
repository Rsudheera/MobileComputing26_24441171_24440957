-- Extend the disposable msg05_ci fixture after worker boundary test.
do $$
declare f jsonb:=current_setting('msg05.fixture')::jsonb; i uuid:=(f->>'i')::uuid;
 c uuid:=(f->>'c')::uuid; sid uuid; did uuid; p jsonb; day date:=(f->>'d')::date+7;
begin
 if current_database()<>'msg05_ci' or session_user<>'postgres' then raise exception 'Disposable CI only'; end if;
 if has_function_privilege('notify_lk_worker','app_private.configure_notify_lk_schedule(uuid,boolean,integer)','EXECUTE')
 or has_table_privilege('notify_lk_worker','app_private.notification_live_test_schedules','SELECT,INSERT,UPDATE,DELETE,TRUNCATE')
 or has_function_privilege('authenticated','app_private.notify_lk_worker_tick(uuid,text)','EXECUTE') then raise exception 'Schedule privileges unsafe'; end if;
 -- Restore the synthetic recipient solely in this disposable clone.
 update public.student_notification_recipients set active=true,permission_status='NOT_REQUIRED',updated_at=clock_timestamp()
 where institute_id=i and student_id=(f->>'s1')::uuid and purpose='CLASS_CHANGE';
 perform set_config('request.jwt.claim.sub',f->>'u',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',f->>'u','role','authenticated','session_id',f->>'us','is_anonymous',false)::text,true);
 p:=public.class_operation(i,'CREATE_SESSION',jsonb_build_object('class_id',c,'starts_at',day::text||'T10:00:00+05:30','ends_at',day::text||'T11:00:00+05:30','venue_name','Synthetic Hall'));
 sid:=(p->>'id')::uuid;
 perform public.class_operation(i,'CANCEL_SESSION',jsonb_build_object('class_id',c,'session_id',sid,'reason','Schedule fixture'));
 select x.id into strict did from app_private.notification_deliveries x join app_private.notification_events e on e.id=x.event_id
 join public.session_change_history h on h.id=e.source_id where x.institute_id=i and x.student_id=(f->>'s1')::uuid and h.session_id=sid and x.initial_status='QUEUED';
 perform set_config('msg05.scheduled_delivery',did::text,false);
end $$;
set session authorization notify_lk_worker;
do $$
declare i uuid:=(current_setting('msg05.fixture')::jsonb->>'i')::uuid;
begin
 if app_private.notify_lk_worker_tick(i,'+94700000001')->>'status' is distinct from 'NOT_DUE' then raise exception 'Default scheduler activated'; end if;
end $$;
reset session authorization;
select app_private.configure_notify_lk_schedule((current_setting('msg05.fixture')::jsonb->>'i')::uuid,true,60);
set session authorization notify_lk_worker;
do $$
declare i uuid:=(current_setting('msg05.fixture')::jsonb->>'i')::uuid; did uuid:=current_setting('msg05.scheduled_delivery')::uuid; p jsonb; aid uuid;
begin
 if app_private.notify_lk_worker_tick(i,'+94700000002')->>'status' is distinct from 'NOT_AUTHORIZED' then raise exception 'Wrong schedule scope'; end if;
 p:=app_private.notify_lk_worker_tick(i,'+94700000001');
 if p->>'status' is distinct from 'STARTED' or p->>'delivery_id' is distinct from did::text then raise exception 'Tick did not claim expected delivery: %',p->>'status'; end if;
 aid:=(p->>'attempt_id')::uuid;
 p:=app_private.notify_lk_worker_tick(i,'+94700000001');
 if p->>'status' is distinct from 'NOT_DUE' or p?'destination' or p?'message_body' then raise exception 'Tick repeated'; end if;
 perform set_config('msg05.scheduled_attempt',aid::text,false);
end $$;
reset session authorization;
update app_private.notification_live_test_schedules set next_run_at=clock_timestamp()-interval '1 second' where institute_id=(current_setting('msg05.fixture')::jsonb->>'i')::uuid;
set session authorization notify_lk_worker;
do $$
declare i uuid:=(current_setting('msg05.fixture')::jsonb->>'i')::uuid; aid uuid:=current_setting('msg05.scheduled_attempt')::uuid;
begin
 if app_private.notify_lk_worker_tick(i,'+94700000001')->>'status' is distinct from 'REVIEW_REQUIRED' then raise exception 'Unresolved attempt not fenced'; end if;
 if app_private.notify_lk_worker_record(i,aid,'+94700000001','ACCEPTED')->>'status' is distinct from 'RECORDED' then raise exception 'Schedule outcome failed'; end if;
end $$;
reset session authorization;
update app_private.notification_live_test_schedules set next_run_at=clock_timestamp()-interval '1 second' where institute_id=(current_setting('msg05.fixture')::jsonb->>'i')::uuid;
set session authorization notify_lk_worker;
do $$
declare i uuid:=(current_setting('msg05.fixture')::jsonb->>'i')::uuid;
begin
 if app_private.notify_lk_worker_tick(i,'+94700000001')->>'status' is distinct from 'BUDGET_EXHAUSTED' then raise exception 'Schedule budget exceeded'; end if;
end $$;
reset session authorization;
select app_private.configure_notify_lk_schedule((current_setting('msg05.fixture')::jsonb->>'i')::uuid,false,60);
set session authorization notify_lk_worker;
do $$
declare i uuid:=(current_setting('msg05.fixture')::jsonb->>'i')::uuid;
begin
 if app_private.notify_lk_worker_tick(i,'+94700000001')->>'status' is distinct from 'NOT_DUE' then raise exception 'Disabled schedule processed'; end if;
end $$;
reset session authorization;
select 'PASS: default off, scoped tick, interval, unresolved halt, budget and disable' as result;
