// SQL driver adapter; transaction promise must resolve after COMMIT ACK.
// No query text or errors are returned to callers. No retry wrapper.
export function createNotifyLkGateway(sql){
 async function call(query){
  return await sql.begin(async tx=>{
   await tx`set local statement_timeout = '8s'`;
   await tx`set local lock_timeout = '3s'`;
   const rows=await query(tx);
   if(rows.length!==1||!Object.hasOwn(rows[0],"result"))throw new Error("Unexpected DB result");
   return rows[0].result;
  });
 }
 return {
  claim:({instituteId,deliveryId,destination})=>call(tx=>tx`select app_private.notify_lk_worker_claim(${instituteId}::uuid,${deliveryId}::uuid,${destination}::text) as result`),
  check:({instituteId,attemptId,destination})=>call(tx=>tx`select app_private.notify_lk_worker_check(${instituteId}::uuid,${attemptId}::uuid,${destination}::text) as result`),
  record:({instituteId,attemptId,destination,outcome})=>call(tx=>tx`select app_private.notify_lk_worker_record(${instituteId}::uuid,${attemptId}::uuid,${destination}::text,${outcome}::text) as result`),
  tick:({instituteId,destination})=>call(tx=>tx`select app_private.notify_lk_worker_tick(${instituteId}::uuid,${destination}::text) as result`)
 };
}
