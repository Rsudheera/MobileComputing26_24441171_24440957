-- SCH-MSG integration. Run on disposable CI or explicitly approved hosted development only.
-- All fixture writes inside a rollback-only subtransaction. No scheduler or provider invocation.
do $sch$
declare u uuid:=gen_random_uuid(); us uuid:=gen_random_uuid(); i uuid:=gen_random_uuid(); ib uuid:=gen_random_uuid();
 m uuid:=gen_random_uuid(); c uuid:=gen_random_uuid(); c2 uuid:=gen_random_uuid(); s1 uuid:=gen_random_uuid(); s2 uuid:=gen_random_uuid(); s3 uuid:=gen_random_uuid();
 d date:=(clock_timestamp() at time zone 'Asia/Colombo')::date+3; sid uuid; original uuid; replacement uuid; newest uuid; ch uuid; h2 uuid; h3 uuid; did uuid; p jsonb; q jsonb; r jsonb; v jsonb;
 baseline bigint; oldclaims text:=current_setting('request.jwt.claims',true); oldsub text:=current_setting('request.jwt.claim.sub',true);
begin
 if current_database() not in ('cls02_ci','postgres') or current_user<>'postgres' then raise exception 'Trusted development/CI only'; end if;
 if exists(select 1 from app_private.notification_simulation_schedules where enabled) then raise exception 'Enabled schedule: abort acceptance'; end if;
 begin
 insert into auth.users(id,email,email_confirmed_at) values(u,'sch-msg-'||u||'@example.invalid',clock_timestamp());
 insert into auth.sessions(id,user_id) values(us,u);
 insert into public.institutes(id,institute_code,name,contact_person_name,contact_email,contact_phone,address,terms_accepted_at,contact_verified_at)
 values(i,'SCH-MSG-'||i,'Synthetic SCH','Synthetic','sch-a@example.invalid','+94700000000','Synthetic',now(),now()),
 (ib,'SCH-MSG-'||ib,'Synthetic foreign','Synthetic','sch-b@example.invalid','+94700000000','Synthetic',now(),now());
 insert into public.institute_memberships(id,institute_id,user_id,role,status,activated_at) values(m,i,u,'OWNER_ADMIN','ACTIVE',now());
 insert into public.classes(id,institute_id,class_code,name,subject) values(c,i,'SCH-A','Synthetic Math','Math'),(c2,ib,'SCH-B','Synthetic foreign','Math');
 insert into public.students(id,institute_id,student_code,full_name,phone_e164) values(s1,i,'SCH-1','Synthetic One','+94700000001'),(s2,i,'SCH-2','Synthetic Two',null),(s3,i,'SCH-3','Synthetic Future','+94700000003');
 insert into public.enrolments(institute_id,student_id,class_id,start_date,created_by_membership_id) values(i,s1,c,d,m),(i,s2,c,d,m),(i,s3,c,d+10,m);
 insert into public.student_notification_recipients(institute_id,student_id,purpose,recipient_type,channel,destination,permission_status,contact_verified_at,contact_verified_by_membership_id)
 values(i,s1,'CLASS_CHANGE','STUDENT','SMS','+94700000001','NOT_REQUIRED',clock_timestamp(),m);
 perform set_config('request.jwt.claim.sub',u::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','session_id',us,'is_anonymous',false)::text,true);
 -- Real writer, not direct synthetic history insertion.
 p:=public.class_operation(i,'CREATE_SESSION',jsonb_build_object('class_id',c,'starts_at',d::text||'T10:00:00+05:30','ends_at',d::text||'T11:00:00+05:30','venue_name','Synthetic Hall'));
 sid:=(p->>'id')::uuid;
 q:=public.preview_session_change_notifications(i,c,sid,null,1);
 if q->'binding' is distinct from 'false'::jsonb or q->'summary' is distinct from '{"affected_count":2,"ready_count":1,"unavailable_count":1}'::jsonb
 or jsonb_array_length(q->'items')<>1 or q->'has_more' is distinct from 'true'::jsonb or q::text like '%+94700000001%' then raise exception 'Preview count/privacy mismatch'; end if;
 r:=public.preview_session_change_notifications(i,c,sid,(q->>'next_after_student_id')::uuid,1);
 if jsonb_array_length(r->'items')<>1 or r->'has_more' is distinct from 'false'::jsonb or r->'items'->0->>'student_id'=q->'items'->0->>'student_id' then raise exception 'Preview cursor mismatch'; end if;
 if exists(select 1 from app_private.notification_events where institute_id=i) then raise exception 'Preview or create emitted event'; end if;
 begin perform public.preview_session_change_notifications(ib,c2,sid); raise exception 'Foreign preview accepted'; exception when insufficient_privilege then null; end;
 begin perform public.class_operation(ib,'CANCEL_SESSION',jsonb_build_object('class_id',c2,'session_id',sid,'reason','Foreign attempt')); raise exception 'Foreign change accepted'; exception when insufficient_privilege then null; end;
 -- Force rollback after actual capture; check source and all evidence rolled back.
 select count(*) into baseline from public.audit_events where institute_id=i;
 begin
 perform public.class_operation(i,'CANCEL_SESSION',jsonb_build_object('class_id',c,'session_id',sid,'reason','Rollback test'));
 if not exists(select 1 from app_private.notification_events where institute_id=i and event_type='SESSION_CANCELLED') then raise exception 'Missing automatic capture'; end if;
 raise sqlstate 'PZ002';
 exception when sqlstate 'PZ002' then null; end;
 if not exists(select 1 from public.sessions where id=sid and status='SCHEDULED') or exists(select 1 from public.session_change_history where institute_id=i)
 or exists(select 1 from app_private.notification_events where institute_id=i) or (select count(*) from public.audit_events where institute_id=i)<>baseline then raise exception 'Rollback leaked evidence'; end if;
 p:=public.class_operation(i,'CANCEL_SESSION',jsonb_build_object('class_id',c,'session_id',sid,'reason','Synthetic cancellation'));
 select id into strict ch from public.session_change_history where institute_id=i and session_id=sid and change_type='CANCEL';
 if p->>'id' is distinct from sid::text then raise exception 'Cancellation API changed'; end if;
 select id into strict did from app_private.notification_deliveries where institute_id=i and student_id=s1 and initial_status='QUEUED';
 if app_private.notification_reservation_failure(i,did) is not null then raise exception 'Valid cancellation fenced'; end if;
 begin perform public.class_operation(i,'CANCEL_SESSION',jsonb_build_object('class_id',c,'session_id',sid,'reason','Duplicate')); raise exception 'Duplicate cancellation accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.preview_session_change_notifications(i,c,sid); raise exception 'Cancelled preview accepted'; exception when invalid_parameter_value then null; end;
 p:=public.class_operation(i,'CREATE_SESSION',jsonb_build_object('class_id',c,'starts_at',(d+1)::text||'T10:00:00+05:30','ends_at',(d+1)::text||'T11:00:00+05:30','venue_name','Synthetic Hall'));
 original:=(p->>'id')::uuid;
 p:=public.class_operation(i,'RESCHEDULE_SESSION',jsonb_build_object('class_id',c,'session_id',original,'starts_at',(d+2)::text||'T10:00:00+05:30','ends_at',(d+2)::text||'T11:00:00+05:30','venue_name','Synthetic Hall','reason','First move'));
 replacement:=(p->>'id')::uuid;
 select id into strict h2 from public.session_change_history where institute_id=i and session_id=original and change_type='RESCHEDULE';
 p:=public.class_operation(i,'RESCHEDULE_SESSION',jsonb_build_object('class_id',c,'session_id',replacement,'starts_at',(d+3)::text||'T10:00:00+05:30','ends_at',(d+3)::text||'T11:00:00+05:30','venue_name','Synthetic Hall','reason','Second move'));
 newest:=(p->>'id')::uuid;
 select id into strict h3 from public.session_change_history where institute_id=i and session_id=replacement and change_type='RESCHEDULE';
 if not exists(select 1 from public.sessions where id=newest and status='SCHEDULED' and rescheduled_from_session_id=replacement)
 or not exists(select 1 from public.sessions where id=replacement and status='RESCHEDULED' and rescheduled_from_session_id=original) then raise exception 'Replacement chain mismatch'; end if;
 if (select count(*) from app_private.notification_events where institute_id=i)<>3 or (select count(*) from app_private.notification_deliveries where institute_id=i)<>6
 or (select count(*) from app_private.notification_deliveries where institute_id=i and student_id=s1 and initial_status='QUEUED')<>3
 or (select count(*) from app_private.notification_deliveries where institute_id=i and student_id=s2 and initial_status='FAILED' and initial_failure_code='RECIPIENT_UNAVAILABLE' and destination is null)<>3
 or exists(select 1 from app_private.notification_deliveries where institute_id=i and student_id=s3) then raise exception 'Roster capture/dedup mismatch'; end if;
 if exists(select 1 from app_private.notification_events e join public.session_change_history h on h.id=e.source_id where e.institute_id=i and (e.source_actor_membership_id<>m or e.occurred_at<>h.changed_at or e.event_type is distinct from case h.change_type when 'CANCEL' then 'SESSION_CANCELLED' else 'SESSION_RESCHEDULED' end)) then raise exception 'Source history mismatch'; end if;
 select d1.id into strict did from app_private.notification_deliveries d1 join app_private.notification_events e on e.id=d1.event_id where e.institute_id=i and e.source_id=h2 and d1.student_id=s1;
 if app_private.notification_reservation_failure(i,did) is distinct from 'SOURCE_CHANGED' then raise exception 'Superseded reschedule not fenced'; end if;
 q:=app_private.reserve_notification_delivery(i,gen_random_uuid(),did);
 if q->>'status' is distinct from 'BLOCKED' or q->>'failure_code' is distinct from 'SOURCE_CHANGED' then raise exception 'Stale reservation not blocked'; end if;
 select d1.id into strict did from app_private.notification_deliveries d1 join app_private.notification_events e on e.id=d1.event_id where e.institute_id=i and e.source_id=h3 and d1.student_id=s1;
 if app_private.notification_reservation_failure(i,did) is not null then raise exception 'Latest change not eligible'; end if;
 q:=app_private.capture_notification_event(i,'SESSION_RESCHEDULED',h3);
 if q->>'status' is distinct from 'EXISTING' or q->'summary'->>'target_count' is distinct from '2' then raise exception 'Capture replay mismatch'; end if;
 update public.student_notification_recipients set active=false,permission_status='REVOKED',updated_at=clock_timestamp() where institute_id=i and student_id=s1 and purpose='CLASS_CHANGE';
 if app_private.notification_reservation_failure(i,did) is distinct from 'RECIPIENT_CHANGED' then raise exception 'Revocation not fenced'; end if;
 if exists(select 1 from app_private.attendance_records where institute_id=i) or exists(select 1 from public.fee_obligations where institute_id=i) or exists(select 1 from public.payment_transactions where institute_id=i) or exists(select 1 from app_private.notification_dispatch_attempts where institute_id=i)
 or has_function_privilege('anon','public.preview_session_change_notifications(uuid,uuid,uuid,uuid,integer)','EXECUTE') or has_function_privilege('authenticated','app_private.capture_notification_event(uuid,text,uuid)','EXECUTE') then raise exception 'Unexpected business writes, dispatch or grants'; end if;
 raise sqlstate 'PZ001';
 exception when sqlstate 'PZ001' then null; end;
 perform set_config('request.jwt.claims',coalesce(oldclaims,''),true);
 perform set_config('request.jwt.claim.sub',coalesce(oldsub,''),true);
 if exists(select 1 from auth.users where id=u) or exists(select 1 from public.institutes where id in(i,ib)) or exists(select 1 from app_private.notification_events where institute_id=i) or exists(select 1 from app_private.notification_queue_events where institute_id=i) then raise exception 'SCH acceptance fixture leaked'; end if;
end
$sch$;
select 'PASS: SCH-MSG preview, cancellation, double reschedule, recipient fences, rollback and no fee/attendance writes' as result;
