import {test} from "node:test";
import assert from "node:assert/strict";
import {createNotifyLkGateway} from "./gateway.mjs";
test("parameterized query and result only after transaction commit",async()=>{
 let steps=[],release;const barrier=new Promise(r=>release=r);
 const tx=async(strings,...values)=>{steps.push({text:strings.join("?"),values});return [{result:{status:"STARTED"}}];};
 const sql={begin:async cb=>{const v=await cb(tx);steps.push("commit_wait");await barrier;steps.push("committed");return v;}};
 let resolved=false;
 const pending=createNotifyLkGateway(sql).claim({instituteId:"i",deliveryId:"d",destination:"phone"}).then(r=>{resolved=true;return r;});
 await new Promise(r=>setImmediate(r));
 assert.equal(resolved,false);assert.equal(steps.at(-1),"commit_wait");assert.deepEqual(steps[2].values,["i","d","phone"]);assert.ok(steps[2].text.includes("notify_lk_worker_claim(?::uuid"));
 release();assert.deepEqual(await pending,{status:"STARTED"});assert.equal(steps.at(-1),"committed");
});
test("commit acknowledgement failure propagates without replay",async()=>{
 let calls=0;const sql={begin:async cb=>{calls++;await cb(async()=>[{result:true}]);throw new Error("commit lost");}};
 await assert.rejects(createNotifyLkGateway(sql).check({instituteId:"i",attemptId:"a",destination:"phone"}));assert.equal(calls,1);
});
