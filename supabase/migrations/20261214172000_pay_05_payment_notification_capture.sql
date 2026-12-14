-- PAY-05.1: capture one payment confirmation intent with each newly committed receipt.
-- No external delivery, historic replay, provider activation or response shape change.
create or replace function app_private.record_cash_payment(target_institute_id uuid,target_student_id uuid,obligation_ids uuid[],request_id uuid,confirmed_amount numeric,payment_reference text default null)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare
 actor uuid; ids uuid[]; prior_ids uuid[]; n integer; total numeric;
 ref text; tx public.payment_transactions%rowtype; items jsonb; result_status text;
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
 end if;
 return jsonb_build_object('status',result_status,'transaction',to_jsonb(tx),'allocations',items);
end $$;
revoke all on function app_private.record_cash_payment(uuid,uuid,uuid[],uuid,numeric,text) from public,anon,authenticated;
grant execute on function app_private.record_cash_payment(uuid,uuid,uuid[],uuid,numeric,text) to authenticated;
