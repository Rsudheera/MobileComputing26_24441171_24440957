import { test } from "node:test";
import assert from "node:assert/strict";
import { sendNotifyLkSms, getNotifyLkAccountStatus, runNotifyLkTelemetryCanary } from "./notify-lk.mjs";

const config = { enabled: true, userId: "12345", apiKey: "fake-test-secret", senderId: "NotifyDEMO" };
const input = { config, destination: "+94771234567", message: "Synthetic receipt R-01 & LKR 1000" };
let unexpectedCalls = 0;
const noCall = () => { unexpectedCalls++; throw new Error("unexpected transport call"); };
const fake = (status, body) => async () => ({ status, text: async () => body });

test("disabled and invalid configuration do not call provider", async () => {
  for (const c of [undefined, {...config, enabled: false}, {...config, enabled: "true"}, {...config, apiKey: ""}, {...config, userId: "abc"}, {...config, senderId: "bad\nname"}]) {
    const result = await sendNotifyLkSms({...input, config:c, transport:noCall});
    assert.equal(result.outcome, "NOT_ATTEMPTED");
  }
  assert.equal((await sendNotifyLkSms(input)).outcome, "NOT_ATTEMPTED");
  assert.equal(unexpectedCalls, 0);
});

test("invalid destination and empty or oversized text are not sent", async () => {
  for (const patch of [{destination:"0771234567"}, {destination:"+14155552671"}, {message:" "}, {message:"x".repeat(622)}, {message:"hello 😀"}]) {
    assert.equal((await sendNotifyLkSms({...input,...patch,transport:noCall})).outcome,"NOT_ATTEMPTED");
  }
  assert.equal(unexpectedCalls, 0);
});

test("form POST, fixed host, no redirect, redacted acceptance, exactly one call", async () => {
  let calls = 0;
  const result = await sendNotifyLkSms({...input,transport:async (url, options) => {
    calls++;
    assert.equal(url,"https://app.notify.lk/api/v1/send");
    assert.equal(options.method,"POST");
    assert.equal(options.redirect,"error");
    assert.ok(options.signal instanceof AbortSignal);
    assert.equal(options.headers["Content-Type"],"application/x-www-form-urlencoded");
    assert.deepEqual(Object.fromEntries(options.body),{user_id:"12345",api_key:"fake-test-secret",sender_id:"NotifyDEMO",to:"94771234567",message:input.message});
    return {status:200,text:async()=>JSON.stringify({status:"success",data:"Sent",echo:config.apiKey})};
  }});
  assert.equal(calls,1);
  assert.deepEqual(result,{outcome:"ACCEPTED",reason:"PROVIDER_ACCEPTANCE",providerReference:null});
});

test("all unconfirmed responses remain unknown, no retries or secret disclosure", async () => {
  for (const transport of [fake(400,'{"status":"error"}'),fake(429,'{"status":"error"}'),fake(500,'{"status":"success"}'),fake(302,""),fake(200,"not json"),fake(200,'{"status":"error"}'),fake(200,'{"status":"success"}'),fake(200,'{"status":"success","data":"Queued"}'),fake(200,'null'),fake(200,"x".repeat(8193)),async()=>{throw new Error(config.apiKey)},async()=>({status:200,text:async()=>{throw new Error("timeout")}})]) {
    let calls=0;
    const result=await sendNotifyLkSms({...input,transport:async(...args)=>{calls++;return transport(...args)}});
    assert.equal(calls,1);
    assert.equal(result.outcome,"UNKNOWN");
    assert.equal(result.providerReference,null);
    assert.ok(!JSON.stringify(result).includes(config.apiKey));
  }
});

test("documented 621 character boundary and unsupported Unicode", async () => {
  let calls = 0;
  const transport = async () => { calls++; return {status:200,text:async()=> '{"status":"success","data":"Sent"}'}; };
  assert.equal((await sendNotifyLkSms({...input,message:"x".repeat(621),transport})).outcome,"ACCEPTED");
  assert.equal((await sendNotifyLkSms({...input,message:"x".repeat(622),transport})).outcome,"NOT_ATTEMPTED");
  assert.equal((await sendNotifyLkSms({...input,message:"Hello é",transport})).reason,"UNSUPPORTED_TEXT");
  assert.equal(calls,1);
});

test("status preflight requires explicit opt-in and credentials but not live send", async () => {
  assert.equal((await getNotifyLkAccountStatus({config,transport:noCall})).reason,"STATUS_CHECK_DISABLED");
  assert.equal((await getNotifyLkAccountStatus({config:{...config,statusCheckEnabled:true,apiKey:""},transport:noCall})).reason,"INVALID_CONFIG");
  assert.equal(unexpectedCalls,0);
  let calls=0;
  const result=await getNotifyLkAccountStatus({config:{...config,enabled:false,statusCheckEnabled:true},transport:async(url,options)=>{
    calls++;
    const parsed=new URL(url);
    assert.equal(parsed.origin+parsed.pathname,"https://app.notify.lk/api/v1/status");
    assert.deepEqual(Object.fromEntries(parsed.searchParams),{user_id:"12345",api_key:"fake-test-secret"});
    assert.equal(options.method,"GET");
    assert.equal(options.redirect,"error");
    assert.equal(options.cache,"no-store");
    assert.ok(options.signal instanceof AbortSignal);
    return {status:200,text:async()=>JSON.stringify({status:"success",data:{active:true,acc_balance:3500,echo:config.apiKey}})};
  }});
  assert.equal(calls,1);
  assert.deepEqual(result,{outcome:"AVAILABLE",reason:null,active:true,balance:3500});
});

test("inactive account and zero balance are valid evidence, not send permission", async () => {
  const result=await getNotifyLkAccountStatus({config:{...config,statusCheckEnabled:true},transport:fake(200,'{"status":"success","data":{"active":false,"acc_balance":0}}')});
  assert.deepEqual(result,{outcome:"AVAILABLE",reason:null,active:false,balance:0});
});

test("status errors and malformed evidence are unknown and redacted", async () => {
  for(const transport of [fake(401,""),fake(302,""),fake(200,"bad json"),fake(200,'{"status":"success","data":{"active":"true","acc_balance":3500}}'),fake(200,'{"status":"success","data":{"active":true,"acc_balance":"3500"}}'),fake(200,'{"status":"success","data":{"active":true,"acc_balance":1e400}}'),async()=>{throw new Error(config.apiKey)}]){
    let calls=0;
    const result=await getNotifyLkAccountStatus({config:{...config,statusCheckEnabled:true},transport:async(...args)=>{calls++;return transport(...args)}});
    assert.equal(calls,1);
    assert.equal(result.outcome,"UNKNOWN");
    assert.equal(result.active,null);
    assert.equal(result.balance,null);
    assert.ok(!JSON.stringify(result).includes(config.apiKey));
  }
});

test("telemetry canary uses identical status transport with only generated dummy credentials",async()=>{
 let calls=0,discarded=0;
 const result=await runNotifyLkTelemetryCanary({config:{userId:"12345",apiKey:"real-test-secret"},transport:async(url,options)=>{
  calls++;
  const u=new URL(url);
  assert.equal(u.origin+u.pathname,"https://app.notify.lk/api/v1/status");
  const id=u.searchParams.get("user_id").slice("telemetry-canary-user-".length);
  assert.match(id,/^[0-9a-f-]{36}$/);
  assert.deepEqual(Object.fromEntries(u.searchParams),{user_id:"telemetry-canary-user-"+id,api_key:"telemetry-canary-key-"+id});
  assert.equal(options.method,"GET");assert.equal(options.redirect,"error");assert.equal(options.cache,"no-store");
  assert.deepEqual(options.headers,{Accept:"application/json"});assert.ok(options.signal instanceof AbortSignal);
  assert.equal(options.body,undefined);
  return {status:401,body:{cancel:async()=>{discarded++;}},text:async()=>assert.fail("never read provider body")};
 }});
 assert.equal(calls,1);assert.equal(discarded,1);
 assert.deepEqual(result,{canaryId:result.canaryId,responseReceived:true,httpStatus:401});
 assert.match(result.canaryId,/^[0-9a-f-]{36}$/);
 assert.ok(!JSON.stringify(result).includes("telemetry-canary-key-"));
});
test("canary never treats a provider success body as actual account acceptance and never retries",async()=>{
 for(const code of [200,400,429,500]){
  let calls=0;
  const r=await runNotifyLkTelemetryCanary({transport:async()=>{calls++;return {status:code,text:async()=>assert.fail("no provider body")};}});
  assert.equal(calls,1);assert.equal(r.responseReceived,true);assert.equal(r.httpStatus,code);
  assert.equal(r.active,undefined);assert.equal(r.balance,undefined);
 }
 let calls=0;
 const r=await runNotifyLkTelemetryCanary({transport:async()=>{calls++;throw Error("secret URL");}});
 assert.equal(calls,1);assert.equal(r.responseReceived,false);assert.equal(r.httpStatus,null);assert.ok(!JSON.stringify(r).includes("secret URL"));
});
