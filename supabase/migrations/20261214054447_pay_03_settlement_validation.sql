-- PAY-03.4 candidate. One shared selection validator for preview and cash recording.
-- Internal helper is called only after lock_people_actor has authorized and locked the institute.
create function app_private.validate_cash_selection(target_institute_id uuid,target_student_id uuid,obligation_ids uuid[])
returns jsonb language plpgsql volatile security invoker set search_path='' as $$
declare ids uuid[]; n integer; matched integer; total numeric; items jsonb;
begin
 if target_student_id is null or obligation_ids is null or array_ndims(obligation_ids) is distinct from 1 or cardinality(obligation_ids) not between 1 and 50 then
   raise exception 'Select 1 to 50 distinct obligations' using errcode='22023',detail='INVALID_PAYMENT_SELECTION';
 end if;
 if array_position(obligation_ids,null) is not null then raise exception 'Null obligation selection' using errcode='22023',detail='INVALID_PAYMENT_SELECTION'; end if;
 select array_agg(distinct x.id order by x.id),count(*)::integer into ids,n from unnest(obligation_ids) x(id);
 if cardinality(ids)<>n then raise exception 'Duplicate obligation selection' using errcode='22023',detail='INVALID_PAYMENT_SELECTION'; end if;
 if not exists(select 1 from public.students s where s.institute_id=target_institute_id and s.id=target_student_id) then
   raise exception 'Student not found' using errcode='22023',detail='INVALID_PAYMENT_SELECTION';
 end if;
 select count(*)::integer,coalesce(sum(o.amount),0),
   coalesce(jsonb_agg(jsonb_build_object('obligation_id',o.id,'class_id',o.class_id,'period_start',o.period_start,'period_end',o.period_end,'due_date',o.due_date,'amount',o.amount,'currency',o.currency) order by o.id),'[]'::jsonb)
 into matched,total,items from public.fee_obligations o where o.institute_id=target_institute_id and o.student_id=target_student_id and o.id=any(ids) and o.amount>0;
 if matched<>n then raise exception 'Obligations must be positive and belong to the selected student and institute' using errcode='22023',detail='INVALID_PAYMENT_SELECTION'; end if;
 if exists(select 1 from public.payment_allocations a where a.institute_id=target_institute_id and a.obligation_id=any(ids)) then
   raise exception 'One or more obligations are already settled' using errcode='23505',detail='OBLIGATION_ALREADY_SETTLED';
 end if;
 if total<=0 or total>999999999999.99 or total<>round(total,2) then
   raise exception 'Selected amount outside supported bounds' using errcode='22023',detail='INVALID_CASH_AMOUNT';
 end if;
 return jsonb_build_object('status','READY','binding',false,'student_id',target_student_id,'currency','LKR','obligation_count',n,'total_amount',total,'items',items);
end $$;
revoke all on function app_private.validate_cash_selection(uuid,uuid,uuid[]) from public,anon,authenticated;

create function app_private.preview_cash_payment(target_institute_id uuid,target_student_id uuid,obligation_ids uuid[])
returns jsonb language plpgsql volatile security definer set search_path='' as $$
begin
 perform app_private.lock_people_actor(target_institute_id,'PAYMENT_RECORD');
 return app_private.validate_cash_selection(target_institute_id,target_student_id,obligation_ids);
end $$;
revoke all on function app_private.preview_cash_payment(uuid,uuid,uuid[]) from public,anon,authenticated;
grant execute on function app_private.preview_cash_payment(uuid,uuid,uuid[]) to authenticated;
create function public.preview_cash_payment(target_institute_id uuid,target_student_id uuid,obligation_ids uuid[])
returns jsonb language sql volatile security invoker set search_path='' as $$
 select app_private.preview_cash_payment(target_institute_id,target_student_id,obligation_ids)
$$;
revoke all on function public.preview_cash_payment(uuid,uuid,uuid[]) from public,anon,authenticated;
grant execute on function public.preview_cash_payment(uuid,uuid,uuid[]) to authenticated;

-- Reuse the exact same payable-selection rules inside the locked recording path.
-- Keep replay before validation of currently unpaid obligations.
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
 end if;
 return jsonb_build_object('status',result_status,'transaction',to_jsonb(tx),'allocations',items);
end $$;
revoke all on function app_private.record_cash_payment(uuid,uuid,uuid[],uuid,numeric,text) from public,anon,authenticated;
grant execute on function app_private.record_cash_payment(uuid,uuid,uuid[],uuid,numeric,text) to authenticated;
