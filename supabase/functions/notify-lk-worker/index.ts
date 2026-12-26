// Machine-only Edge Function. Do not use SUPABASE_DB_URL or service_role.
// Dedicated credential is provisioned separately after migration approval.
import postgres from "npm:postgres@3.4.7";
import {createNotifyLkWorkerHandler} from "./handler.mjs";
import {createNotifyLkGateway} from "./gateway.mjs";
const env=(name:string)=>Deno.env.get(name);
const readConfig=()=>({
 enabled:env("NOTIFY_LK_ENABLED")==="true",
 statusCheckEnabled:env("NOTIFY_LK_STATUS_CHECK_ENABLED")==="true",
 telemetryCanaryEnabled:env("NOTIFY_LK_TELEMETRY_CANARY_ENABLED")==="true",
 statusUrlTelemetryApproved:env("NOTIFY_LK_STATUS_URL_TELEMETRY_APPROVED")==="true",
 scheduleEnabled:env("NOTIFY_LK_SCHEDULE_ENABLED")==="true",
 workerToken:env("NOTIFY_LK_WORKER_TOKEN"),
 schedulerToken:env("NOTIFY_LK_SCHEDULER_TOKEN"),
 userId:env("NOTIFY_LK_USER_ID"),apiKey:env("NOTIFY_LK_API_KEY"),senderId:env("NOTIFY_LK_SENDER_ID"),
 instituteId:env("NOTIFY_LK_TEST_INSTITUTE_ID"),destination:env("NOTIFY_LK_TEST_DESTINATION"),
 minBalance:Number(env("NOTIFY_LK_MIN_BALANCE")??"0")
});
function connect(){
 const raw=env("NOTIFY_LK_WORKER_DB_URL"),ca=env("NOTIFY_LK_WORKER_DB_CA");
 if(!raw||!ca||!ca.includes("-----BEGIN CERTIFICATE-----"))throw new Error("Worker DB unavailable");
 const u=new URL(raw);
 const ref="gbyvposqacszorbagsuy";
 // Only this development project, dedicated username, no connection overrides.
 const direct=u.hostname===`db.${ref}.supabase.co`&&u.username==="notify_lk_worker"&&(u.port==="5432"||u.port==="");
 const pooled=/^[a-z0-9.-]+\.pooler\.supabase\.com$/.test(u.hostname)&&u.username===`notify_lk_worker.${ref}`&&["5432","6543"].includes(u.port);
 if(!["postgres:","postgresql:"].includes(u.protocol)||(!direct&&!pooled)||u.pathname!=="/postgres"||!u.password||u.search||u.hash)throw new Error("Worker DB unavailable");
 return postgres(raw,{ssl:{rejectUnauthorized:true,ca},prepare:false,max:1,connect_timeout:5,idle_timeout:5,connection:{application_name:"notify-lk-worker"},onnotice:()=>{}});
}
Deno.serve(async req=>{
 let client:ReturnType<typeof connect>|undefined;
 const gateway=()=>createNotifyLkGateway(client??=connect());
 const db={
  health:()=>gateway().health(),
  claim:(input:Parameters<ReturnType<typeof gateway>["claim"]>[0])=>gateway().claim(input),
  check:(input:Parameters<ReturnType<typeof gateway>["check"]>[0])=>gateway().check(input),
  record:(input:Parameters<ReturnType<typeof gateway>["record"]>[0])=>gateway().record(input),
  tick:(input:Parameters<ReturnType<typeof gateway>["tick"]>[0])=>gateway().tick(input)
 };
 try{return await createNotifyLkWorkerHandler({readConfig,db,transport:fetch,
  canaryControl:(id:string)=>console.info("notify_lk_telemetry_control:"+id)})(req);}
 catch{return new Response('{"status":"WORKER_UNAVAILABLE"}',{status:503,headers:{"content-type":"application/json","cache-control":"no-store"}});}
 finally{if(client){try{await client.end({timeout:1});}catch{/* no logs or retry */}}}
});
