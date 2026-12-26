import { test } from "node:test";
import assert from "node:assert/strict";
import { sendNotifyLkSms } from "./notify-lk.mjs";

const config = { enabled: true, userId: "12345", apiKey: "fake-test-secret", senderId: "NotifyDEMO" };
const input = { config, destination: "+94771234567", message: "Synthetic receipt R-01 & LKR 1000" };
const noCall = () => { assert.fail("transport must not be called"); };
const fake = (status, body) => async () => ({ status, text: async () => body });

test("disabled and invalid configuration do not call provider", async () => {
  for (const c of [undefined, {...config, enabled: false}, {...config, enabled: "true"}, {...config, apiKey: ""}, {...config, userId: "abc"}, {...config, senderId: "bad\nname"}]) {
    const result = await sendNotifyLkSms({...input, config:c, transport:noCall});
    assert.equal(result.outcome, "NOT_ATTEMPTED");
  }
  assert.equal((await sendNotifyLkSms(input)).outcome, "NOT_ATTEMPTED");
});

test("invalid destination and empty or oversized text are not sent", async () => {
  for (const patch of [{destination:"0771234567"}, {destination:"+14155552671"}, {message:" "}, {message:"x".repeat(481)}]) {
    assert.equal((await sendNotifyLkSms({...input,...patch,transport:noCall})).outcome,"NOT_ATTEMPTED");
  }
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
  for (const transport of [fake(400,'{"status":"error"}'),fake(429,'{"status":"error"}'),fake(500,'{"status":"success"}'),fake(302,""),fake(200,"not json"),fake(200,'{"status":"error"}'),fake(200,'null'),fake(200,"x".repeat(8193)),async()=>{throw new Error(config.apiKey)},async()=>({status:200,text:async()=>{throw new Error("timeout")}})]) {
    let calls=0;
    const result=await sendNotifyLkSms({...input,transport:async(...args)=>{calls++;return transport(...args)}});
    assert.equal(calls,1);
    assert.equal(result.outcome,"UNKNOWN");
    assert.equal(result.providerReference,null);
    assert.ok(!JSON.stringify(result).includes(config.apiKey));
  }
});
