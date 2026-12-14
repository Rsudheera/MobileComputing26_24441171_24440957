-- Append to the PAY history fixture before rollback.
do $$
declare f uuid; n text;
begin
 if current_database()<>'cls02_ci' or (select count(*) from public.payment_transactions)<>3 then raise exception 'Receipt fixture missing'; end if;
 select id,receipt_number into f,n from public.payment_transactions where institute_id=current_setting('ph.ib')::uuid;
 perform set_config('receipt.foreign_id',f::text,true);
 perform set_config('receipt.foreign_number',n,true);
 perform set_config('receipt.baseline',(select jsonb_build_array((select count(*) from public.payment_transactions),(select count(*) from public.payment_allocations),(select count(*) from public.audit_events),(select count(*) from app_private.notification_events),(select count(*) from app_private.notification_deliveries))::text),true);
end $$;
set local role authenticated;
do $$
declare i uuid:=current_setting('ph.ia')::uuid; t uuid:=current_setting('ph.txa')::uuid; d jsonb; err text; n text;
begin
 perform set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub','00000000-0000-0000-0000-000000000001','role','authenticated','session_id','00000000-0000-0000-0000-000000000002','is_anonymous',false)::text,true);
 d:=public.get_payment_receipt_document(i,t); n:=d->>'receipt_number';
 if d->>'schema_version' is distinct from '1' or n !~ '^RCPT-[0-9A-F]{32}$'
 or d->'payment'->>'amount' is distinct from '3200.00' or d->'payment'->>'currency' is distinct from 'LKR'
 or d->'payment'->>'method' is distinct from 'CASH' or d->'payment'->>'timezone' is distinct from 'Asia/Colombo'
 or d->'institute'->>'name' is distinct from 'Allocation A' or d->'student'->>'name' is distinct from 'Synthetic A'
 or jsonb_array_length(d->'allocations')<>2 or (select sum((a->>'amount')::numeric) from jsonb_array_elements(d->'allocations') a)<>3200
 or not exists(select 1 from jsonb_array_elements(d->'allocations') a where a->>'amount'='1200.00' and a->>'period_end_inclusive'='2028-02-29')
 or d?'transaction' or d->'student'?'id' or d->'student'?'phone' or d->'institute'?'address' then raise exception 'Receipt projection incorrect'; end if;
 if d is distinct from public.get_payment_receipt_document(i,null,' '||lower(n)||' ') then raise exception 'Receipt lookup mismatch'; end if;
 perform set_config('receipt.expected',d::text,true);
 begin perform public.get_payment_receipt_document(i,current_setting('receipt.foreign_id')::uuid); raise exception 'Foreign receipt accepted'; exception when invalid_parameter_value then get stacked diagnostics err=pg_exception_detail; if err is distinct from 'PAYMENT_NOT_FOUND' then raise; end if; end;
 begin perform public.get_payment_receipt_document(i,null,current_setting('receipt.foreign_number')); raise exception 'Foreign receipt number accepted'; exception when invalid_parameter_value then get stacked diagnostics err=pg_exception_detail; if err is distinct from 'PAYMENT_NOT_FOUND' then raise; end if; end;
 begin perform public.get_payment_receipt_document(i,t,n); raise exception 'Ambiguous lookup accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.get_payment_receipt_document(current_setting('ph.ib')::uuid,current_setting('receipt.foreign_id')::uuid); raise exception 'Foreign tenant accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('ph.restricted'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('ph.restricted'),'role','authenticated','session_id',current_setting('ph.rs'),'is_anonymous',false)::text,true);
 begin perform public.get_payment_receipt_document(i,t); raise exception 'Restricted staff accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claim.sub',current_setting('ph.staff'),true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('ph.staff'),'role','authenticated','session_id',current_setting('ph.ss'),'is_anonymous',false)::text,true);
 begin perform public.get_payment_receipt_document(i,t); raise exception 'Revoked staff accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
insert into public.membership_permissions(institute_id,membership_id,permission_code,granted_by_membership_id)
values(current_setting('ph.ia')::uuid,current_setting('ph.ms')::uuid,'PAYMENT_RECORD',current_setting('ph.ma')::uuid);
set local role authenticated;
do $$ begin
 if public.get_payment_receipt_document(current_setting('ph.ia')::uuid,current_setting('ph.txa')::uuid) is distinct from current_setting('receipt.expected')::jsonb then raise exception 'Delegated document read failed'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',current_setting('ph.staff'),'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.get_payment_receipt_document(current_setting('ph.ia')::uuid,current_setting('ph.txa')::uuid); raise exception 'Invalid session accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
delete from public.membership_permissions where membership_id=current_setting('ph.ms')::uuid and permission_code='PAYMENT_RECORD';
do $$ begin
 if (select jsonb_build_array((select count(*) from public.payment_transactions),(select count(*) from public.payment_allocations),(select count(*) from public.audit_events),(select count(*) from app_private.notification_events),(select count(*) from app_private.notification_deliveries))) is distinct from current_setting('receipt.baseline')::jsonb then raise exception 'Document reads modified data'; end if;
 if has_function_privilege('anon','public.get_payment_receipt_document(uuid,uuid,text)','EXECUTE') or not has_function_privilege('authenticated','public.get_payment_receipt_document(uuid,uuid,text)','EXECUTE') or (select prosecdef from pg_proc where oid='public.get_payment_receipt_document(uuid,uuid,text)'::regprocedure) then raise exception 'Document grants incorrect'; end if;
end $$;
select 'PAY-05.2 receipt projection assertions completed' as test_result;
rollback;
