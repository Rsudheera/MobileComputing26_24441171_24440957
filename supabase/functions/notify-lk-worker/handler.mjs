// Dependency-free HTTP worker core. Runtime injects dedicated DB gateway. Never log request/payload/URLs.
import { getNotifyLkAccountStatus, sendNotifyLkSms, runNotifyLkTelemetryCanary } from "../_shared/notify-lk.mjs";

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;
const NUMBER = /^\+947[0-9]{8}$/;
const TOKEN = /^[A-Za-z0-9_-]{43,128}$/;
const json = (status, body) => new Response(JSON.stringify(body), {
  status, headers: {"Content-Type":"application/json","Cache-Control":"no-store","X-Content-Type-Options":"nosniff"}
});
const fail = (status, code) => json(status,{status:code});
const validToken = value => typeof value === "string" && TOKEN.test(value);
async function tokenMatches(expected, actual) {
  if (!validToken(expected) || !validToken(actual)) return false;
  const encoder = new TextEncoder();
  const [a,b] = await Promise.all([expected,actual].map(x=>crypto.subtle.digest("SHA-256",encoder.encode(x))));
  const aa=new Uint8Array(a),bb=new Uint8Array(b);
  let diff=0; for(let n=0;n<aa.length;n++) diff|=aa[n]^bb[n];
  return diff===0;
}
async function readRequest(req) {
  if (req.headers.get("content-type")?.split(";")[0].trim().toLowerCase()!=="application/json" || !req.body) throw new Error("invalid body");
  const declared=req.headers.get("content-length");
  if(declared!==null && (!/^\d+$/.test(declared)||Number(declared)>512)) throw new Error("invalid length");
  const reader=req.body.getReader();
  let size=0; const chunks=[];
  try {
    for(;;){
      const {done,value}=await reader.read();
      if(done) break;
      size+=value.byteLength;
      if(size>512){await reader.cancel();throw new Error("oversize");}
      chunks.push(value);
    }
  } finally {reader.releaseLock();}
  const bytes=new Uint8Array(size); let offset=0;
  for(const chunk of chunks){bytes.set(chunk,offset);offset+=chunk.byteLength;}
  const body=JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
  if(!body||typeof body!=="object"||Array.isArray(body))throw new Error("invalid shape");
  const keys=Object.keys(body).sort().join(",");
  if(["status","tick","database_check","telemetry_canary"].includes(body.action)&&keys==="action")return body;
  if(body.action==="dispatch"&&keys==="action,delivery_id"&&typeof body.delivery_id==="string"&&UUID.test(body.delivery_id))return body;
  throw new Error("invalid shape");
}
const validProvider = c=>typeof c?.userId==="string"&&/^\d+$/.test(c.userId)&&typeof c.apiKey==="string"&&!!c.apiKey&&!/\s/.test(c.apiKey)&&c.senderId==="NotifyDEMO";
const validBalanceFloor = c=>typeof c.minBalance==="number"&&Number.isFinite(c.minBalance)&&c.minBalance>0;
const validScope = c=>validProvider(c)&&typeof c.instituteId==="string"&&UUID.test(c.instituteId)&&typeof c.destination==="string"&&NUMBER.test(c.destination)&&validBalanceFloor(c);
const canaryAllowed = c=>c?.telemetryCanaryEnabled===true&&
 [c.enabled,c.statusCheckEnabled,c.scheduleEnabled,c.statusUrlTelemetryApproved].every(v=>v===false);
const sameScope = (a,b)=>b.telemetryCanaryEnabled!==true&&validScope(b)&&b.enabled===true&&b.statusCheckEnabled===true&&b.statusUrlTelemetryApproved===true&&["instituteId","destination","senderId","userId","apiKey","minBalance","workerToken"].every(k=>a[k]===b[k]);
const validClaim = (c, scope, did)=>c?.status==="STARTED"&&c.may_send===true&&c.dispatch_mode==="NOTIFY_LK"&&c.institute_id===scope.instituteId&&typeof c.delivery_id==="string"&&UUID.test(c.delivery_id)&&(did===undefined||c.delivery_id===did)&&typeof c.attempt_id==="string"&&UUID.test(c.attempt_id)&&c.destination===scope.destination&&c.sender_id===scope.senderId&&typeof c.message_body==="string"&&typeof c.outcome_deadline==="string"&&Number.isFinite(Date.parse(c.outcome_deadline));

/**
 * db.claim({instituteId,deliveryId,destination}): resolves ONLY after known commit.
 * db.check({instituteId,attemptId,destination}): boolean, no payload.
 * db.record({...scope,outcome}): resolves ONLY after known outcome commit.
 * Never transparently retry claim/transport. A lost commit is NOT authorization.
 */
export function createNotifyLkWorkerHandler({readConfig,db,transport,now=Date.now,canaryControl=(id)=>{}}) {
 return async req=>{
  try {
   if(req.method!=="POST")return fail(405,"METHOD_NOT_ALLOWED");
   const config=readConfig();
   if(!validToken(config?.workerToken))return fail(503,"WORKER_UNCONFIGURED");
   const operator=await tokenMatches(config.workerToken,req.headers.get("x-notify-worker-token"));
   const scheduler=config.schedulerToken!==config.workerToken&&await tokenMatches(config.schedulerToken,req.headers.get("x-notify-scheduler-token"));
   if(!operator&&!scheduler)return fail(401,"UNAUTHORIZED");
   let body;
   try{body=await readRequest(req);}catch{return fail(400,"INVALID_REQUEST");}
   const scheduled=body.action==="tick";
   if(scheduled?!scheduler:!operator)return fail(401,"UNAUTHORIZED");
   // Operator-only, independent of status/dispatch/schedule flags. The gateway
   // must perform a read-only transaction and acknowledge COMMIT. Never claim.
   if(body.action==="database_check"){
    if(typeof db?.health!=="function")return fail(503,"DATABASE_CHECK_FAILED");
    let healthy=false;
    try{healthy=await db.health();}catch{/* never expose database errors */}
    if(healthy!==true)return fail(503,"DATABASE_CHECK_FAILED");
    return json(200,{status:"DATABASE_READY",read_only:true,worker_identity_verified:true,restricted_permissions_verified:true,commit_confirmed:true});
   }
   // No real credentials, DB gateway, claim, scheduling or send in this path.
   // The operator must explicitly enable the canary while all live flags are off.
   if(body.action==="telemetry_canary"){
    if(config.telemetryCanaryEnabled!==true)return fail(503,"TELEMETRY_CANARY_DISABLED");
    if(!canaryAllowed(config)||typeof transport!=="function")return fail(503,"TELEMETRY_CANARY_UNSAFE_CONFIGURATION");
    const current=readConfig();
    if(!canaryAllowed(current)||current.workerToken!==config.workerToken)return fail(503,"CONFIGURATION_CHANGED");
    const evidence=await runNotifyLkTelemetryCanary({transport});
    // Deliberate positive control: UUID only, not either dummy credential,
    // request URL, actual credentials, provider response or error.
    try{canaryControl(evidence.canaryId);}catch{/* cannot establish log coverage */}
    return json(evidence.responseReceived?200:503,{
      status:evidence.responseReceived?"TELEMETRY_CANARY_RESPONSE":"TELEMETRY_CANARY_UNCONFIRMED",
      canary_id:evidence.canaryId,synthetic_only:true,
      response_received:evidence.responseReceived,provider_http_status:evidence.httpStatus
    });
   }
   if(body.action==="status"){
    if(config.statusCheckEnabled!==true)return fail(503,"STATUS_CHECK_DISABLED");
    if(config.telemetryCanaryEnabled===true)return fail(503,"TELEMETRY_CANARY_ACTIVE");
    if(config.statusUrlTelemetryApproved!==true)return fail(503,"STATUS_TELEMETRY_NOT_APPROVED");
    if(!validProvider(config)||!validBalanceFloor(config)||typeof transport!=="function")return fail(503,"INVALID_CONFIGURATION");
    const result=await getNotifyLkAccountStatus({config,transport});
    if(result.outcome!=="AVAILABLE")return fail(503,"STATUS_UNCONFIRMED");
    return json(200,{status:"ACCOUNT_STATUS",active:result.active,balance:result.balance,minimum_balance:config.minBalance,ready:result.active&&result.balance>=config.minBalance});
   }
   if(config.enabled!==true)return fail(503,"DISPATCH_DISABLED");
   if(config.telemetryCanaryEnabled===true)return fail(503,"TELEMETRY_CANARY_ACTIVE");
   if(scheduled&&config.scheduleEnabled!==true)return fail(503,"SCHEDULE_DISABLED");
   if(config.statusCheckEnabled!==true||!validScope(config)||typeof transport!=="function"||!db||
      !["claim","check","record",...(scheduled?["tick"]:[])].every(k=>typeof db[k]==="function"))return fail(503,"INVALID_CONFIGURATION");
   if(config.statusUrlTelemetryApproved!==true)return fail(503,"STATUS_TELEMETRY_NOT_APPROVED");
   // Positive preflight is not a guarantee of affordability or acceptance.
   const status=await getNotifyLkAccountStatus({config,transport});
   if(status.outcome!=="AVAILABLE")return fail(503,"STATUS_UNCONFIRMED");
   if(!status.active||status.balance<config.minBalance)return fail(503,"ACCOUNT_NOT_READY");
   const stillEnabled=()=>{const current=readConfig();return sameScope(config,current)&&(!scheduled||(current.scheduleEnabled===true&&current.schedulerToken===config.schedulerToken));};
   if(!stillEnabled())return fail(503,"CONFIGURATION_CHANGED");
   const scope={instituteId:config.instituteId,destination:config.destination};
   let claim;
   try{claim=scheduled?await db.tick(scope):await db.claim({...scope,deliveryId:body.delivery_id});}
   catch{return fail(503,"CLAIM_UNCONFIRMED");}
   if(claim?.may_send===false&&["NOT_AUTHORIZED","NO_WORK","BLOCKED",...(scheduled?["NOT_DUE","BUSY","REVIEW_REQUIRED","BUDGET_EXHAUSTED"]:[])].includes(claim.status))return json(200,{status:claim.status});
   if(!validClaim(claim,config,body.delivery_id))return fail(503,"CLAIM_UNCONFIRMED");
   const attempt={...scope,attemptId:claim.attempt_id};
   const record=async outcome=>{
    try{
     const r=await db.record({...attempt,outcome});
     if(r?.status!=="RECORDED"||r.attempt_id!==attempt.attemptId||r.outcome!==outcome||r.dispatch_mode!=="NOTIFY_LK")return fail(503,"OUTCOME_UNCONFIRMED");
     return json(200,{status:"RECORDED",attempt_id:attempt.attemptId,outcome});
    }catch{return fail(503,"OUTCOME_UNCONFIRMED");}
   };
   // Reserve time for the adapter's 10s timeout. No external send if stale,
   // scope changed or final consent/source/disable check fails.
   const deadline=Date.parse(claim.outcome_deadline);
   if(deadline-now()<=10000||!stillEnabled())return await record("NOT_ATTEMPTED");
   let checked=false;
   try{checked=await db.check(attempt);}catch{/* no handoff */}
   if(checked!==true||deadline-now()<=10000||!stillEnabled())return await record("NOT_ATTEMPTED");
   let outcome="UNKNOWN";
   try{
    const sent=await sendNotifyLkSms({config,destination:claim.destination,message:claim.message_body,transport});
    if(["ACCEPTED","UNKNOWN","NOT_ATTEMPTED"].includes(sent.outcome))outcome=sent.outcome;
   }catch{/* may have reached provider; never retry */}
   return await record(outcome);
  }catch{return fail(503,"WORKER_UNAVAILABLE");}
 };
}
