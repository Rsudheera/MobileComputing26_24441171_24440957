-- PAY-05.2: minimized, read-only receipt document projection.
create function public.get_payment_receipt_document(target_institute_id uuid,target_transaction_id uuid default null,target_receipt_number text default null)
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare detail jsonb; tx jsonb; inst jsonb; items jsonb; total numeric; tz text;
begin
 detail:=public.get_payment_details(target_institute_id,target_transaction_id,target_receipt_number);
 tx:=detail->'transaction'; tz:=detail->>'timezone';
 select jsonb_build_object('name',i.name,'code',i.institute_code) into inst
 from public.institutes i where i.id=target_institute_id;
 if inst is null then raise exception 'Institute unavailable' using errcode='42501'; end if;
 select coalesce(jsonb_agg(jsonb_build_object('class_name',a->>'class_name','class_code',a->>'class_code',
 'period_start',a->>'period_start','period_end_inclusive',((a->>'period_end')::date-1)::text,
 'amount',to_char((a->>'amount')::numeric,'FM999999999990.00')) order by ord),'[]'::jsonb),
 coalesce(sum((a->>'amount')::numeric),0) into items,total
 from jsonb_array_elements(detail->'allocations') with ordinality as x(a,ord);
 if total is distinct from (tx->>'amount')::numeric or total<=0
 or jsonb_array_length(items) not between 1 and 50 or tx->>'currency' is distinct from 'LKR'
 or tx->>'method' is distinct from 'CASH' then
 raise exception 'Receipt ledger inconsistent' using errcode='55000',detail='RECEIPT_LEDGER_INCONSISTENT';
 end if;
 return jsonb_build_object('schema_version',1,'receipt_number',tx->>'receipt_number',
 'institute',inst,'student',jsonb_build_object('name',detail->'student'->>'student_name','code',detail->'student'->>'student_code'),
 'payment',jsonb_build_object('amount',to_char(total,'FM999999999990.00'),'currency','LKR','method','CASH',
 'collected_at_local',to_char((tx->>'collected_at')::timestamptz at time zone tz,'YYYY-MM-DD HH24:MI:SS'),'timezone',tz),
 'allocations',items,'directory_names','CURRENT');
end $$;
revoke all on function public.get_payment_receipt_document(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.get_payment_receipt_document(uuid,uuid,text) to authenticated;
