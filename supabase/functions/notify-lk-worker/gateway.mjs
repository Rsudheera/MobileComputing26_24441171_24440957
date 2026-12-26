// SQL driver adapter; transaction promise must resolve after COMMIT ACK.
// No query text or errors are returned to callers. No retry wrapper.
export function createNotifyLkGateway(sql){
 async function call(query,readOnly=false){
  return await sql.begin(async tx=>{
   if(readOnly)await tx`set transaction read only`;
   await tx`set local statement_timeout = '8s'`;
   await tx`set local lock_timeout = '3s'`;
   const rows=await query(tx);
   if(rows.length!==1||!Object.hasOwn(rows[0],"result"))throw new Error("Unexpected DB result");
   return rows[0].result;
  });
 }
 return {
  // Catalog-only probe. No business-table reads, claims, writes or provider calls.
  // A false or missing result must never be treated as a healthy connection.
  health:()=>call(tx=>tx`
   select (
    session_user='notify_lk_worker' and current_user='notify_lk_worker'
    and current_database()='postgres'
    and current_setting('transaction_read_only')='on'
    and exists(select 1 from pg_catalog.pg_roles r where r.rolname=current_user
      and r.rolcanlogin and not r.rolsuper and not r.rolbypassrls
      and not r.rolcreaterole and not r.rolcreatedb and not r.rolinherit and not r.rolreplication
      and not exists(select 1 from pg_catalog.pg_auth_members m where m.member=r.oid))
    and has_schema_privilege(current_user,'app_private','USAGE')
    and not has_schema_privilege(current_user,'app_private','CREATE')
    and has_function_privilege(current_user,'app_private.notify_lk_worker_claim(uuid,uuid,text)','EXECUTE')
    and has_function_privilege(current_user,'app_private.notify_lk_worker_check(uuid,uuid,text)','EXECUTE')
    and has_function_privilege(current_user,'app_private.notify_lk_worker_record(uuid,uuid,text,text)','EXECUTE')
    and has_function_privilege(current_user,'app_private.notify_lk_worker_tick(uuid,text)','EXECUTE')
    and not has_function_privilege(current_user,'app_private.configure_notify_lk_test(uuid,text,integer)','EXECUTE')
    and not has_function_privilege(current_user,'app_private.configure_notify_lk_schedule(uuid,boolean,integer)','EXECUTE')
    and not has_function_privilege(current_user,'app_private.disable_notify_lk_test(uuid)','EXECUTE')
    and not has_function_privilege(current_user,'app_private.claim_notify_lk_test_delivery(uuid,uuid)','EXECUTE')
    and not has_function_privilege(current_user,'app_private.record_notify_lk_test_outcome(uuid,uuid,text)','EXECUTE')
    and not exists(
      select 1 from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
      where n.nspname='app_private'
        and c.relname in ('notification_deliveries','notification_dispatch_attempts','notification_live_test_config','notification_live_outcomes','notification_live_test_schedules')
        and (has_table_privilege(current_user,c.oid,'SELECT,INSERT,UPDATE,DELETE,TRUNCATE,REFERENCES,TRIGGER')
          or has_any_column_privilege(current_user,c.oid,'SELECT,INSERT,UPDATE,REFERENCES') or not c.relrowsecurity)
    )
    and (select count(*) from pg_catalog.pg_class c join pg_catalog.pg_namespace n on n.oid=c.relnamespace
         where n.nspname='app_private' and c.relname in ('notification_deliveries','notification_dispatch_attempts','notification_live_test_config','notification_live_outcomes','notification_live_test_schedules'))=5
   ) as result
  `,true),
  claim:({instituteId,deliveryId,destination})=>call(tx=>tx`select app_private.notify_lk_worker_claim(${instituteId}::uuid,${deliveryId}::uuid,${destination}::text) as result`),
  check:({instituteId,attemptId,destination})=>call(tx=>tx`select app_private.notify_lk_worker_check(${instituteId}::uuid,${attemptId}::uuid,${destination}::text) as result`),
  record:({instituteId,attemptId,destination,outcome})=>call(tx=>tx`select app_private.notify_lk_worker_record(${instituteId}::uuid,${attemptId}::uuid,${destination}::text,${outcome}::text) as result`),
  tick:({instituteId,destination})=>call(tx=>tx`select app_private.notify_lk_worker_tick(${instituteId}::uuid,${destination}::text) as result`)
 };
}
