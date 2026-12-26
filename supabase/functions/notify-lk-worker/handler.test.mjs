import {test} from "node:test";
import assert from "node:assert/strict";
import {createNotifyLkWorkerHandler} from "./handler.mjs";
const i="10000000-0000-4000-8000-000000000001",did="10000000-0000-4000-8000-000000000002",aid="10000000-0000-4000-8000-000000000003";
const token="test_only_abcdefghijklmnopqrstuvwxyz_1234567890";
const cfg={enabled:true,statusCheckEnabled:true,statusUrlTelemetryApproved:true,workerToken:token,userId:"123",apiKey:"fake-secret",senderId:"NotifyDEMO",instituteId:i,destination:"+94700000001",minBalance:5};
const time=Date.parse("2026-12-26T10:00:00Z");
function fixture(options={}){
 let config={...cfg,...options.config},calls=[],records=[];
 const claim={status:"STARTED",may_send:true,dispatch_mode:"NOTIFY_LK",institute_id:i,delivery_id:did,attempt_id:aid,destination:cfg.destination,sender_id:cfg.senderId,message_body:"Synthetic tuition notice",outcome_deadline:new Date(time+120000).toISOString(),...options.claim};
 const db={
  claim:async input=>{calls.push("claim");assert.deepEqual(input,{instituteId:i,deliveryId:did,destination:cfg.destination});if(options.claimError)throw new Error("secret");return claim;},
  check:async input=>{calls.push("check");assert.deepEqual(input,{instituteId:i,attemptId:aid,destination:cfg.destination});if(options.disableAtCheck)config={...config,enabled:false};if(options.checkError)throw new Error("secret");return options.checkResult??true;},
  record:async input=>{calls.push("record");records.push(input);if(options.recordError)throw new Error("secret");return {status:"RECORDED",attempt_id:aid,outcome:input.outcome,dispatch_mode:"NOTIFY_LK"};}
 };
 const transport=async(url,opts)=>{
  if(new URL(url).pathname.endsWith("/status")){
   calls.push("status");
   return {status:200,text:async()=>JSON.stringify(options.status??{status:"success",data:{active:true,acc_balance:20}})};
  }
  calls.push("send");
  assert.equal(opts.method,"POST");assert.equal(opts.body.get("to"),"94700000001");assert.equal(opts.body.get("message"),"Synthetic tuition notice");
  if(options.sendError)throw new Error("fake-secret");
  return {status:200,text:async()=>JSON.stringify({status:"success",data:"Sent"})};
 };
 return {calls,records,handle:createNotifyLkWorkerHandler({readConfig:()=>config,db,transport,now:()=>time})};
}
const req=(body={action:"dispatch",delivery_id:did},t=token,method="POST")=>new Request("https://example.invalid/notify-lk-worker",{method,headers:{"content-type":"application/json","x-notify-worker-token":t},...(method==="POST"?{body:JSON.stringify(body)}:{})});
async function run(f,r=req()){const res=await f.handle(r);return {http:res.status,body:await res.json()};}
test("method, authorization, invalid body, strict scope and disabled dispatch never touch database or provider",async()=>{
 for(const [options,request,code] of [
  [{},req(undefined,token,"GET"),"METHOD_NOT_ALLOWED"],
  [{},req(undefined,"wrong"),"UNAUTHORIZED"],
  [{config:{workerToken:""}},req(),"WORKER_UNCONFIGURED"],
  [{},req({action:"dispatch",delivery_id:did,institute_id:i}),"INVALID_REQUEST"],
  [{},req({action:"dispatch",delivery_id:"bad"}),"INVALID_REQUEST"],
  [{},req({action:"status",extra:"x".repeat(600)}),"INVALID_REQUEST"],
  [{config:{enabled:false}},req(),"DISPATCH_DISABLED"],
  [{config:{statusCheckEnabled:false}},req(),"INVALID_CONFIGURATION"],
  [{config:{minBalance:0}},req(),"INVALID_CONFIGURATION"]
 ]){const f=fixture(options);assert.equal((await run(f,request)).body.status,code);assert.deepEqual(f.calls,[]);}
});
test("explicit status preflight works with dispatch disabled, never returns credentials",async()=>{
 const f=fixture({config:{enabled:false}});
 assert.deepEqual(await run(f,req({action:"status"})),{http:200,body:{status:"ACCOUNT_STATUS",active:true,balance:20,minimum_balance:5,ready:true}});
 assert.deepEqual(f.calls,["status"]);
 const d=fixture({config:{statusCheckEnabled:false}});
 assert.equal((await run(d,req({action:"status"}))).body.status,"STATUS_CHECK_DISABLED");assert.deepEqual(d.calls,[]);
});
test("inactive, insufficient and ambiguous account status do not claim",async()=>{
 for(const data of [{active:false,acc_balance:20},{active:true,acc_balance:4},{active:true,acc_balance:"20"}]){
  const f=fixture({status:{status:"success",data}});assert.equal((await run(f)).http,503);assert.deepEqual(f.calls,["status"]);
 }
});
test("fresh committed claim, final check, exactly one send, durable acceptance",async()=>{
 const f=fixture();const r=await run(f);
 assert.deepEqual(r,{http:200,body:{status:"RECORDED",attempt_id:aid,outcome:"ACCEPTED"}});
 assert.deepEqual(f.calls,["status","claim","check","send","record"]);
 assert.equal(f.records[0].outcome,"ACCEPTED");
 assert.ok(!JSON.stringify(r).includes(cfg.apiKey));assert.ok(!JSON.stringify(r).includes(cfg.destination));
});
test("denied/replayed claim and ambiguous claim never send or record",async()=>{
 for(const options of [{claim:{status:"NOT_AUTHORIZED",may_send:false}},{claimError:true},{claim:{destination:"+94700000002"}},{claim:{delivery_id:aid}},{claim:{may_send:false}}]){
  const f=fixture(options);await run(f);assert.deepEqual(f.calls,["status","claim"]);assert.deepEqual(f.records,[]);
 }
});
test("expired, revoked, disabled or uncertain final check records non-attempt",async()=>{
 for(const options of [{claim:{outcome_deadline:new Date(time+5000).toISOString()}},{checkResult:false},{checkError:true},{disableAtCheck:true}]){
  const f=fixture(options);const r=await run(f);assert.equal(r.body.outcome,"NOT_ATTEMPTED");assert.equal(f.records.length,1);assert.ok(!f.calls.includes("send"));
 }
});
test("ambiguous provider outcome recorded once; ambiguous record never resends",async()=>{
 const f=fixture({sendError:true});assert.equal((await run(f)).body.outcome,"UNKNOWN");assert.deepEqual(f.calls,["status","claim","check","send","record"]);
 const g=fixture({recordError:true});assert.deepEqual(await run(g),{http:503,body:{status:"OUTCOME_UNCONFIRMED"}});assert.deepEqual(g.calls,["status","claim","check","send","record"]);
});

const schedulerToken="schedule_only_abcdefghijklmnopqrstuvwxyz_1234567890";
function tickFixture(options={}){
 const calls=[];let config={...cfg,schedulerToken,scheduleEnabled:true,...options.config};
 const db={
  claim:async()=>{throw new Error("manual claim not permitted");},
  tick:async input=>{calls.push("tick");assert.deepEqual(input,{instituteId:i,destination:cfg.destination});return options.claim??{status:"NOT_DUE",may_send:false};},
  check:async()=>{calls.push("check");return true;},
  record:async input=>{calls.push("record");return {status:"RECORDED",attempt_id:aid,outcome:input.outcome,dispatch_mode:"NOTIFY_LK"};}
 };
 const transport=async(url)=>{if(new URL(url).pathname.endsWith("/status")){calls.push("status");return {status:200,text:async()=> '{"status":"success","data":{"active":true,"acc_balance":20}}'};}calls.push("send");return {status:200,text:async()=> '{"status":"success","data":"Sent"}'};};
 const handle=createNotifyLkWorkerHandler({readConfig:()=>config,db,transport,now:()=>time});
 const request=(body={action:"tick"},header="x-notify-scheduler-token",value=schedulerToken)=>new Request("https://example.invalid",{method:"POST",headers:{"content-type":"application/json",[header]:value},body:JSON.stringify(body)});
 return {calls,handle,request};
}
test("scheduler token scoped to tick and disabled schedule never calls provider",async()=>{
 for(const [options,body,header,value,code] of [
  [{},{action:"dispatch",delivery_id:did},undefined,undefined,"UNAUTHORIZED"],
  [{},{action:"status"},undefined,undefined,"UNAUTHORIZED"],
  [{},{action:"tick"},"x-notify-worker-token",token,"UNAUTHORIZED"],
  [{config:{scheduleEnabled:false}},undefined,undefined,undefined,"SCHEDULE_DISABLED"],
  [{config:{schedulerToken:token}},undefined,"x-notify-scheduler-token",token,"UNAUTHORIZED"]
 ]){const f=tickFixture(options);assert.equal((await run(f,f.request(body,header,value))).body.status,code);assert.deepEqual(f.calls,[]);}
});
test("scheduled tick no work, budget or uncertain outcome never sends",async()=>{
 for(const status of ["NOT_DUE","NO_WORK","REVIEW_REQUIRED","BUDGET_EXHAUSTED","BUSY"]){
  const f=tickFixture({claim:{status,may_send:false}});assert.equal((await run(f,f.request())).body.status,status);assert.deepEqual(f.calls,["status","tick"]);
 }
});
test("scheduled tick processes one freshly committed scoped claim",async()=>{
 const f=tickFixture({claim:{status:"STARTED",may_send:true,dispatch_mode:"NOTIFY_LK",institute_id:i,delivery_id:did,attempt_id:aid,destination:cfg.destination,sender_id:cfg.senderId,message_body:"Synthetic SMS",outcome_deadline:new Date(time+120000).toISOString()}});
 assert.equal((await run(f,f.request())).body.outcome,"ACCEPTED");
 assert.deepEqual(f.calls,["status","tick","check","send","record"]);
});

test("status preflight telemetry gate denies before any network, even when dispatch enabled",async()=>{
 for(const enabled of [false,true]){
  const f=fixture({config:{enabled,statusUrlTelemetryApproved:false}});
  assert.deepEqual(await run(f,req({action:"status"})),{http:503,body:{status:"STATUS_TELEMETRY_NOT_APPROVED"}});
  assert.deepEqual(f.calls,[]);
  if(enabled){assert.equal((await run(f)).body.status,"STATUS_TELEMETRY_NOT_APPROVED");assert.deepEqual(f.calls,[]);}
 }
 const tick=tickFixture({config:{statusUrlTelemetryApproved:false}});
 assert.equal((await run(tick,tick.request())).body.status,"STATUS_TELEMETRY_NOT_APPROVED");assert.deepEqual(tick.calls,[]);
});
test("status reports account readiness without touching queue or provider send",async()=>{
 for(const [active,balance,ready] of [[true,5,true],[true,4,false],[false,20,false]]){
  const f=fixture({config:{enabled:false},status:{status:"success",data:{active,acc_balance:balance}}});
  assert.deepEqual(await run(f,req({action:"status"})),{http:200,body:{status:"ACCOUNT_STATUS",active,balance,minimum_balance:5,ready}});
  assert.deepEqual(f.calls,["status"]);
 }
 const bad=fixture({config:{enabled:false,minBalance:0}});
 assert.equal((await run(bad,req({action:"status"}))).body.status,"INVALID_CONFIGURATION");assert.deepEqual(bad.calls,[]);
 const uncertain=fixture({config:{enabled:false},status:{status:"success",data:{active:true,acc_balance:"20",api_key:"fake-secret"}}});
 assert.deepEqual(await run(uncertain,req({action:"status"})),{http:503,body:{status:"STATUS_UNCONFIRMED"}});
 assert.deepEqual(uncertain.calls,["status"]);
});
test("database health is operator-only, strict and independent of disabled flags",async()=>{
 const calls=[];
 const db={health:async()=>{calls.push("health");return true;}};
 const handle=createNotifyLkWorkerHandler({readConfig:()=>({...cfg,enabled:false,statusCheckEnabled:false,statusUrlTelemetryApproved:false,scheduleEnabled:false,schedulerToken}),db,transport:async()=>{throw new Error("provider call prohibited");}});
 const f={handle};
 const denied=await run(f,req({action:"database_check"},"wrong"));assert.equal(denied.body.status,"UNAUTHORIZED");
 const scheduler=tickFixture();
 const noOperator=scheduler.request({action:"database_check"});
 assert.equal((await run(f,noOperator)).body.status,"UNAUTHORIZED");
 assert.equal((await run(f,req({action:"database_check",institute_id:i}))).body.status,"INVALID_REQUEST");
 assert.deepEqual(calls,[]);
 assert.deepEqual(await run(f,req({action:"database_check"})),{http:200,body:{status:"DATABASE_READY",read_only:true,worker_identity_verified:true,restricted_permissions_verified:true,commit_confirmed:true}});
 assert.deepEqual(calls,["health"]);
});
test("database probe failure and malformed result are redacted and never claim or send",async()=>{
 for(const health of [undefined,async()=>false,async()=>({result:true}),async()=>{throw new Error("sensitive database URL");}]){
  const handle=createNotifyLkWorkerHandler({readConfig:()=>({...cfg,enabled:false}),db:{health,claim:async()=>{assert.fail("claim");}},transport:async()=>{assert.fail("transport");}});
  assert.deepEqual(await run({handle},req({action:"database_check"})),{http:503,body:{status:"DATABASE_CHECK_FAILED"}});
 }
});

const canaryOff={enabled:false,statusCheckEnabled:false,scheduleEnabled:false,statusUrlTelemetryApproved:false,telemetryCanaryEnabled:false};
const canaryOn={...canaryOff,telemetryCanaryEnabled:true};
function canaryFixture(patch={},transportImpl){
 const calls=[],controls=[];let config={...cfg,...canaryOff,schedulerToken,...patch};
 const db=new Proxy({}, {get(){calls.push("database");throw Error("DB must not be used");}});
 const handle=createNotifyLkWorkerHandler({readConfig:()=>config,db,canaryControl:id=>controls.push(id),transport:async(url,options)=>{
  calls.push("transport");
  const u=new URL(url);assert.equal(u.origin+u.pathname,"https://app.notify.lk/api/v1/status");
  assert.equal(options.method,"GET");assert.equal(options.redirect,"error");
  assert.match(u.searchParams.get("user_id"),/^telemetry-canary-user-/);
  assert.match(u.searchParams.get("api_key"),/^telemetry-canary-key-/);
  assert.ok(!url.includes(cfg.apiKey));
  return transportImpl?transportImpl(url,options):{status:401};
 }});
 return {handle,calls,controls};
}
test("canary auth and strict shape reject before transport; default is disabled",async()=>{
 const f=canaryFixture();
 assert.deepEqual(await run(f,req({action:"telemetry_canary"})),{http:503,body:{status:"TELEMETRY_CANARY_DISABLED"}});
 const g=canaryFixture(canaryOn);
 assert.equal((await run(g,req({action:"telemetry_canary"},"wrong"))).body.status,"UNAUTHORIZED");
 assert.equal((await run(g,tickFixture().request({action:"telemetry_canary"}))).body.status,"UNAUTHORIZED");
 for(const extra of [{api_key:"override"},{user_id:"override"},{url:"https://example.invalid"},{canary_id:"override"}]){
  assert.equal((await run(g,req({action:"telemetry_canary",...extra}))).body.status,"INVALID_REQUEST");
 }
 assert.deepEqual(f.calls,[]);assert.deepEqual(g.calls,[]);assert.deepEqual(g.controls,[]);
});
test("canary refuses if any live flag is enabled or unspecified",async()=>{
 for(const flag of ["enabled","statusCheckEnabled","scheduleEnabled","statusUrlTelemetryApproved"]){
  for(const value of [true,undefined]){
   const f=canaryFixture({...canaryOn,[flag]:value});
   assert.deepEqual(await run(f,req({action:"telemetry_canary"})),{http:503,body:{status:"TELEMETRY_CANARY_UNSAFE_CONFIGURATION"}});
   assert.deepEqual(f.calls,[]);assert.deepEqual(f.controls,[]);
  }
 }
});
test("canary uses exactly one dummy GET, returns evidence and logs only UUID control",async()=>{
 const f=canaryFixture(canaryOn);
 const r=await run(f,req({action:"telemetry_canary"}));
 assert.equal(r.http,200);
 assert.deepEqual(r.body,{status:"TELEMETRY_CANARY_RESPONSE",canary_id:r.body.canary_id,synthetic_only:true,response_received:true,provider_http_status:401});
 assert.match(r.body.canary_id,/^[0-9a-f-]{36}$/);assert.deepEqual(f.controls,[r.body.canary_id]);assert.deepEqual(f.calls,["transport"]);
 assert.ok(!JSON.stringify(r).includes(cfg.apiKey));assert.ok(!JSON.stringify(r).includes("telemetry-canary-key-"));
});
test("canary failure returns bounded evidence with no error or retry",async()=>{
 const f=canaryFixture(canaryOn,()=>{throw Error("secret URL");});
 const r=await run(f,req({action:"telemetry_canary"}));
 assert.deepEqual(r,{http:503,body:{status:"TELEMETRY_CANARY_UNCONFIRMED",canary_id:r.body.canary_id,synthetic_only:true,response_received:false,provider_http_status:null}});
 assert.deepEqual(f.calls,["transport"]);assert.deepEqual(f.controls,[r.body.canary_id]);
});
test("canary enabled independently blocks actual status, manual and scheduled dispatch even with other flags enabled",async()=>{
 const f=fixture({config:{telemetryCanaryEnabled:true}});
 assert.equal((await run(f,req({action:"status"}))).body.status,"TELEMETRY_CANARY_ACTIVE");
 assert.equal((await run(f)).body.status,"TELEMETRY_CANARY_ACTIVE");assert.deepEqual(f.calls,[]);
 const tick=tickFixture({config:{telemetryCanaryEnabled:true}});
 assert.equal((await run(tick,tick.request())).body.status,"TELEMETRY_CANARY_ACTIVE");assert.deepEqual(tick.calls,[]);
});
test("canary configuration change before transport is rejected",async()=>{
 let reads=0,calls=0;
 const handle=createNotifyLkWorkerHandler({readConfig:()=>({...cfg,...canaryOn,...(++reads>1?{statusCheckEnabled:true}:{})}),db:{},transport:async()=>{calls++;throw Error("unexpected");}});
 assert.equal((await run({handle},req({action:"telemetry_canary"}))).body.status,"CONFIGURATION_CHANGED");assert.equal(calls,0);
});
