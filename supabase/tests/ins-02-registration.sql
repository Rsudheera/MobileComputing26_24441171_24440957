-- Run after approved migration on development. Existing confirmed disposable user with a live session required.
-- Substitute fixture user UUID privately; do not commit tokens or real IDs. All writes roll back.
begin;
do $$
declare
 u uuid := '00000000-0000-0000-0000-000000000001';
 s uuid; e text;
begin
 select a.email into e from auth.users a where a.id=u and a.email_confirmed_at is not null and not coalesce(a.is_anonymous,false);
 select id into s from auth.sessions where user_id=u and (not_after is null or not_after>now()) order by created_at desc limit 1;
 if e is null or s is null then raise exception 'Confirmed test account with live session required'; end if;
 perform set_config('ins02.user',u::text,true); perform set_config('ins02.session',s::text,true); perform set_config('ins02.email',e,true);
end $$;
set local role authenticated;
do $$
declare u uuid:=current_setting('ins02.user')::uuid; s uuid:=current_setting('ins02.session')::uuid; e text:=current_setting('ins02.email');
 k uuid:=gen_random_uuid(); r jsonb; repeat_result jsonb; other jsonb; iid uuid;
begin
 perform set_config('request.jwt.claim.sub',u::text,true);
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','session_id',s,'is_anonymous',false)::text,true);
 begin perform public.register_institute(k,'Synthetic Institute','Synthetic',e,'+94700000000','Synthetic address','Asia/Colombo',false); raise exception 'Missing terms accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.register_institute(k,'Synthetic Institute','Synthetic','wrong@example.invalid','+94700000000','Synthetic address','Asia/Colombo',true); raise exception 'Unverified contact accepted'; exception when insufficient_privilege then null; end;
 begin perform public.register_institute(k,'Synthetic Institute','Synthetic',e,'123','Synthetic address','Asia/Colombo',true); raise exception 'Invalid phone accepted'; exception when invalid_parameter_value then null; end;
 begin perform public.register_institute(k,'Synthetic Institute','Synthetic',e,'+94700000000','Synthetic address','Invalid/Zone',true); raise exception 'Invalid timezone accepted'; exception when invalid_parameter_value then null; end;
 r:=public.register_institute(k,'Synthetic Institute','Synthetic',e,'+94700000000','Synthetic address','Asia/Colombo',true);
 iid:=(r->>'institute_id')::uuid;
 repeat_result:=public.register_institute(k,'Synthetic Institute','Synthetic',e,'+94700000000','Synthetic address','Asia/Colombo',true);
 if r is distinct from repeat_result or r->>'status'<>'ACTIVE' then raise exception 'Idempotency failed'; end if;
 if not app_private.is_owner_admin(iid) or not exists(select id from public.institutes where id=iid) then raise exception 'Owner bootstrap failed'; end if;
 if (select count(id) from public.institute_memberships where institute_id=iid and user_id=u and role='OWNER_ADMIN')<>1 then raise exception 'Owner membership count failed'; end if;
 if (select count(id) from public.audit_events where institute_id=iid and action='INSTITUTE_REGISTER')<>1 then raise exception 'Audit count failed'; end if;
 begin perform public.register_institute(k,'Changed institute','Synthetic',e,'+94700000000','Synthetic address','Asia/Colombo',true); raise exception 'Key reused with changed payload'; exception when invalid_parameter_value then null; end;
 other:=public.register_institute(gen_random_uuid(),'Synthetic Second Institute','Synthetic',e,'+94700000000','Synthetic address','Asia/Colombo',true);
 if other->>'institute_id'=r->>'institute_id' or other->>'institute_code'=r->>'institute_code' then raise exception 'Institute code collision'; end if;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','session_id',gen_random_uuid(),'is_anonymous',false)::text,true);
 begin perform public.register_institute(gen_random_uuid(),'Synthetic Institute','Synthetic',e,'+94700000000','Synthetic address','Asia/Colombo',true); raise exception 'Missing session accepted'; exception when insufficient_privilege then null; end;
 perform set_config('request.jwt.claims',jsonb_build_object('sub',u,'role','authenticated','session_id',s,'is_anonymous',true)::text,true);
 begin perform public.register_institute(gen_random_uuid(),'Synthetic Institute','Synthetic',e,'+94700000000','Synthetic address','Asia/Colombo',true); raise exception 'Anonymous identity accepted'; exception when insufficient_privilege then null; end;
end $$;
reset role;
set local role anon;
do $$ begin
 begin perform public.register_institute(gen_random_uuid(),'Synthetic Institute','Synthetic','a@example.invalid','+94700000000','Synthetic address','Asia/Colombo',true); raise exception 'Anon execute allowed'; exception when insufficient_privilege then null; end;
end $$;
reset role;
select 'INS-02 registration assertions completed' as test_result;
rollback;
