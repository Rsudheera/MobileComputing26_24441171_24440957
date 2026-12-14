-- MSG-02.2 extension: run in the open transaction of the verified MSG-02.1
-- rollback fixture. CI concatenates its exact body without the final rollback.
do $$
declare ia uuid:=current_setting('attclose.ia')::uuid; ib uuid:=current_setting('attclose.ib')::uuid;
 d date:=(clock_timestamp() at time zone 'Asia/Colombo')::date; queued uuid; missing uuid; total integer;
begin
 if current_database()<>'cls02_ci' or (select count(*) from app_private.notification_events)<>9 then raise exception 'MSG history CI fixture missing'; end if;
 select id into queued from app_private.notification_deliveries where institute_id=ia and initial_status='QUEUED' and recipient_snapshot->>'purpose'='PAYMENT';
 select id into missing from app_private.notification_deliveries where institute_id=ia and initial_failure_code='RECIPIENT_UNAVAILABLE' order by id limit 1;
 select count(*) into total from app_private.notification_deliveries where institute_id=ia;
 if queued is null or missing is null or total<7 then raise exception 'Expected history fixture missing'; end if;
 -- Bounds derive from stored capture times rather than the CI host's calendar day.
 perform set_config('msg.history_from',(select min((captured_at at time zone 'Asia/Colombo')::date)::text from app_private.notification_deliveries where institute_id=ia),true);
 perform set_config('msg.history_to',(select (max((captured_at at time zone 'Asia/Colombo')::date)+1)::text from app_private.notification_deliveries where institute_id=ia),true);
 perform set_config('msg.history_queued',queued::text,true); perform set_config('msg.history_missing',missing::text,true);
 perform set_config('msg.history_total',total::text,true);
 perform set_config('msg.history_expected',(select jsonb_agg(id order by captured_at desc,id)::text from app_private.notification_deliveries where institute_id=ia),true);
 perform set_config('msg.history_audits',(select count(*)::text from public.audit_events),true);
end $$;
set local role authenticated;
do $$
declare ia uuid:=current_setting('attclose.ia')::uuid; ib uuid:=current_setting('attclose.ib')::uuid;
 lo text:=current_setting('msg.history_from'); hi text:=current_setting('msg.history_to');
 qid uuid:=current_setting('msg.history_queued')::uuid; mid uuid:=current_setting('msg.history_missing')::uuid;
 p jsonb; q jsonb; d jsonb; ids jsonb:='[]'::jsonb; cursor_at timestamptz; cursor_id uuid; n integer:=0; err text;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 p:=public.list_notification_history(ia,lo,hi,page_size=>100);
 if p->>'date_basis'<>'CAPTURED_AT' or p->>'timezone'<>'Asia/Colombo' or p->>'institute_id'<>ia::text
 or p->'summary'->>'delivery_count'<>current_setting('msg.history_total') or p->'summary'->>'queued_count'<>'5'
 or p->'summary'->>'suppressed_count'<>'1' or p->'summary'->>'sent_count'<>'0' or p->'summary'->>'delivered_count'<>'0'
 or (p->'summary'->>'failed_count')::int<>(p->'summary'->>'delivery_count')::int-6
 or p->'has_more' is distinct from 'false'::jsonb or p->'next_cursor' is distinct from 'null'::jsonb then raise exception 'History summary mismatch'; end if;
 if exists(select 1 from jsonb_array_elements(p->'items') x where x?'destination' or x?'message_body' or x?'recipient_snapshot' or x?'recipient_id' or x?'guardian_id'
 or x?'permission_recorded_by_membership_id' or x?'contact_verified_by_membership_id'
 or (x->>'destination_masked' is not null and x->>'destination_masked' !~ '^[*]{3}[0-9]{4}$')
 or x->>'attempt_count'<>'0' or x->'provider_reference' is distinct from 'null'::jsonb) then raise exception 'History privacy/status mismatch'; end if;
 d:=public.get_notification_details(ia,qid);
 if d->>'delivery_id'<>qid::text or d->>'delivery_status'<>'QUEUED' or d->>'initial_status'<>'QUEUED' or d->>'destination_masked'<>'***0001'
 or d->>'permission_status'<>'NOT_REQUIRED' or d->>'template_version'<>'1' or d->'sms'->'provider_verified' is distinct from 'false'::jsonb
 or d->>'contact_verified_at' is null or d?'message_body' or d?'destination' or d?'recipient_snapshot' then raise exception 'Detail evidence mismatch'; end if;
 q:=public.get_notification_details(ia,mid);
 if q->>'delivery_status'<>'FAILED' or q->>'failure_code'<>'RECIPIENT_UNAVAILABLE'
 or q->'destination_masked' is distinct from 'null'::jsonb or q->'sms' is distinct from 'null'::jsonb then raise exception 'Missing recipient status mismatch'; end if;
 p:=public.list_notification_history(ia,lo,hi,target_event_type=>'PAYMENT_CONFIRMED',status_filter=>'QUEUED',target_student_id=>(d->>'student_id')::uuid,target_source_id=>(d->>'source_id')::uuid);
 if p->'summary'->>'delivery_count'<>'1' or p->'items'->0->>'delivery_id'<>qid::text then raise exception 'Combined filters mismatch'; end if;
 p:=public.list_notification_history(ia,lo,hi,target_student_id=>current_setting('attclose.sb')::uuid);
 if p->'summary'->>'delivery_count'<>'0' or p->'items' is distinct from '[]'::jsonb then raise exception 'Foreign student existence leaked'; end if;
 p:=public.list_notification_history(ia,lo,hi,status_filter=>'DELIVERED');
 if p->'summary'->>'delivery_count'<>'0' then raise exception 'Queued was treated as delivered'; end if;
 p:=public.list_notification_history(ia,((lo::date)-1)::text,lo);
 if p->'summary'->>'delivery_count'<>'0' then raise exception 'Exclusive date boundary mismatch'; end if;
 loop
   n:=n+1; if n>100 then raise exception 'Pagination did not terminate'; end if;
   p:=public.list_notification_history(ia,lo,hi,after_captured_at=>cursor_at,after_delivery_id=>cursor_id,page_size=>2);
   if p->'summary'->>'delivery_count'<>current_setting('msg.history_total') or jsonb_array_length(p->'items')>2 then raise exception 'Page summary mismatch'; end if;
   ids:=ids||coalesce((select jsonb_agg(x->'delivery_id' order by ord) from jsonb_array_elements(p->'items') with ordinality as z(x,ord)),'[]'::jsonb);
   exit when p->'has_more' is distinct from 'true'::jsonb;
   cursor_at:=(p->'next_cursor'->>'after_captured_at')::timestamptz; cursor_id:=(p->'next_cursor'->>'after_delivery_id')::uuid;
   if cursor_at is null or cursor_id is null then raise exception 'Incomplete cursor'; end if;
 end loop;
 if ids is distinct from current_setting('msg.history_expected')::jsonb or p->'next_cursor' is distinct from 'null'::jsonb then raise exception 'Pagination lost or repeated rows'; end if;
 begin perform public.list_notification_history(ia,lo,hi,page_size=>0); raise exception 'Invalid page size accepted'; exception when invalid_parameter_value then get stacked diagnostics err=pg_exception_detail; if err is distinct from 'INVALID_NOTIFICATION_FILTER' then raise; end if; end;
 begin perform public.list_notification_history(ia,'2026-02-30',hi); raise exception 'Invalid date accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.list_notification_history(ia,lo,lo); raise exception 'Empty range accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.list_notification_history(ia,lo,hi,status_filter=>'INVALID'); raise exception 'Invalid status accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.list_notification_history(ia,lo,hi,target_event_type=>'BIRTHDAY'); raise exception 'Invalid event accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.list_notification_history(ia,lo,hi,after_delivery_id=>qid); raise exception 'Unpaired cursor accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.list_notification_history(ib,lo,hi); raise exception 'Cross tenant list allowed'; exception when insufficient_privilege then null; end;
 begin perform public.get_notification_details(ib,qid); raise exception 'Cross tenant detail allowed'; exception when insufficient_privilege then null; end;
 begin perform public.get_notification_details(ia,gen_random_uuid()); raise exception 'Unknown detail accepted'; exception when invalid_parameter_value then get stacked diagnostics err=pg_exception_detail; if err is distinct from 'NOTIFICATION_NOT_FOUND' then raise; end if; end;
 begin perform 1 from app_private.notification_delivery_state; raise exception 'Direct projection allowed'; exception when insufficient_privilege then null; end;
 begin perform app_private.notification_history_rows(ia); raise exception 'Direct helper allowed'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('attclose.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('attclose.staff'),'role','authenticated','session_id',current_setting('attclose.ss'),'is_anonymous',false)::text,true);
 begin perform public.list_notification_history(ia,lo,hi); raise exception 'Payment-only staff read history'; exception when insufficient_privilege then null; end;
 begin perform public.get_notification_details(ia,qid); raise exception 'Payment-only staff read detail'; exception when insufficient_privilege then null; end;
end $$;
reset role;
insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id)
values(current_setting('attclose.ia')::uuid,current_setting('attclose.ms')::uuid,'NOTIFICATION_MANAGE',current_setting('attclose.ma')::uuid);
set local role authenticated;
do $$ declare p jsonb;
begin
 p:=public.list_notification_history(current_setting('attclose.ia')::uuid,current_setting('msg.history_from'),current_setting('msg.history_to'));
 if p->'summary'->>'delivery_count'<>current_setting('msg.history_total') then raise exception 'Delegated history mismatch'; end if;
 p:=public.get_notification_details(current_setting('attclose.ia')::uuid,current_setting('msg.history_queued')::uuid);
 if p->>'delivery_status'<>'QUEUED' then raise exception 'Delegated detail mismatch'; end if;
end $$;
reset role;
delete from public.membership_permissions where membership_id=current_setting('attclose.ms')::uuid and permission_code='NOTIFICATION_MANAGE';
set local role authenticated;
do $$ begin
 begin perform public.get_notification_details(current_setting('attclose.ia')::uuid,current_setting('msg.history_queued')::uuid); raise exception 'Revoked permission still effective'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
 if (select count(*) from public.audit_events)::text<>current_setting('msg.history_audits')
 or (select count(*) from app_private.notification_events)<>9
 or (select count(*) from app_private.notification_deliveries)::text<>current_setting('msg.history_total') then raise exception 'Read API wrote history or audits'; end if;
 if has_function_privilege('anon','public.list_notification_history(uuid,text,text,text,text,uuid,uuid,timestamptz,uuid,integer)','EXECUTE')
 or has_function_privilege('anon','public.get_notification_details(uuid,uuid)','EXECUTE')
 or not has_function_privilege('authenticated','public.list_notification_history(uuid,text,text,text,text,uuid,uuid,timestamptz,uuid,integer)','EXECUTE')
 or not has_function_privilege('authenticated','public.get_notification_details(uuid,uuid)','EXECUTE')
 or has_table_privilege('authenticated','app_private.notification_delivery_state','SELECT') then raise exception 'Notification history grants mismatch'; end if;
end $$;
select 'MSG-02.2 notification history assertions completed' as test_result;
rollback;
