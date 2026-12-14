-- MSG-03.3 second rollback fixture: acceptance fence and delegated resend
-- after early permanent rejection, without resetting automatic retry budget.
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; did uuid; other_d uuid; q jsonb; a jsonb; o jsonb;
begin
 if current_database()<>'cls02_ci' then raise exception 'CI only'; end if;
 select d.id into did from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.institute_id=i and e.event_type='ATTENDANCE_PRESENT' and d.initial_status='QUEUED';
 select d.id into other_d from app_private.notification_deliveries d join app_private.notification_events e on e.id=d.event_id where e.institute_id=i and e.event_type='ATTENDANCE_ABSENT' and d.initial_status='QUEUED';
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),did);
 a:=app_private.begin_notification_dispatch(i,(q->>'reservation_id')::uuid);
 if a->>'status'<>'STARTED' then raise exception 'Accepted fixture start failed'; end if;
 perform set_config('msgt.accepted',a->>'attempt_id',true); perform set_config('msgt.accepted_delivery',did::text,true);
 o:=app_private.record_notification_simulation_outcome(i,(a->>'attempt_id')::uuid,'ACCEPTED');
 if o->>'outcome'<>'ACCEPTED' then raise exception 'Acceptance fixture failed'; end if;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),other_d);
 a:=app_private.begin_notification_dispatch(i,(q->>'reservation_id')::uuid);
 if a->>'status'<>'STARTED' then raise exception 'Permanent rejection fixture start failed'; end if;
 perform set_config('msgt.failed',a->>'attempt_id',true); perform set_config('msgt.failed_delivery',other_d::text,true);
 o:=app_private.record_notification_simulation_outcome(i,(a->>'attempt_id')::uuid,'REJECTED_FINAL');
 if o->>'outcome'<>'REJECTED_FINAL' then raise exception 'Rejection fixture failed'; end if;
 perform set_config('msgt.audit',(select count(*)::text from public.audit_events),true);
end $$;
insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id)
values(current_setting('attclose.ia')::uuid,current_setting('attclose.ms')::uuid,'NOTIFICATION_MANAGE',current_setting('attclose.ma')::uuid);
set local role authenticated;
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; q jsonb;
begin
 perform set_config('request.jwt.claim.sub',current_setting('attclose.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attclose.staff'),'role','authenticated','session_id',current_setting('attclose.ss'),'is_anonymous',false)::text,true);
 q:=public.request_notification_resend(i,current_setting('msgt.accepted_delivery')::uuid,current_setting('msgt.accepted')::uuid,gen_random_uuid(),'Synthetic resend review');
 if q->>'status'<>'ALREADY_ACCEPTED' then raise exception 'Accepted message resend allowed'; end if;
 q:=public.request_notification_resend(i,current_setting('msgt.failed_delivery')::uuid,current_setting('msgt.failed')::uuid,gen_random_uuid(),'Synthetic provider recovery');
 if q->>'status'<>'RESEND_QUEUED' or q->>'requested_by_membership_id'<>current_setting('attclose.ms') then raise exception 'Delegated resend failed'; end if;
end $$;
reset role;
alter table app_private.notification_queue_events disable trigger reject_notification_queue_change;
update app_private.notification_queue_events set recorded_at=recorded_at-interval '10 minutes',lease_until=lease_until-interval '10 minutes' where delivery_id=current_setting('msgt.failed_delivery')::uuid and action='RESERVED';
alter table app_private.notification_queue_events enable trigger reject_notification_queue_change;
do $$
declare i uuid:=current_setting('attclose.ia')::uuid; did uuid:=current_setting('msgt.failed_delivery')::uuid; q jsonb; a jsonb; o jsonb;
begin
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),did);
 a:=app_private.begin_notification_dispatch(i,(q->>'reservation_id')::uuid);
 if a->>'status'<>'STARTED' or a->>'attempt_number'<>'2' then raise exception 'Early manual attempt missing'; end if;
 o:=app_private.record_notification_simulation_outcome(i,(a->>'attempt_id')::uuid,'REJECTED_RETRYABLE');
 if o->'retry_at' is distinct from 'null'::jsonb then raise exception 'Manual attempt reopened automatic budget'; end if;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),did);
 if q->>'status'<>'NO_WORK' then raise exception 'Third attempt eligible after manual failure'; end if;
 if (select count(*) from app_private.notification_manual_resends)<>1
 or (select count(*) from app_private.notification_dispatch_attempts)<>3
 or (select count(*) from public.audit_events)<>current_setting('msgt.audit')::integer+1 then raise exception 'Terminal path totals mismatch'; end if;
end $$;
select 'MSG-03.3 terminal resend assertions completed' as test_result;
rollback;
