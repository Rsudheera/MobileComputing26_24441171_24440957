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

test("health uses read-only catalog transaction, waits for commit and returns only boolean",async()=>{
 const calls=[];let release;
 const barrier=new Promise(r=>release=r);
 const tx=async(strings,...values)=>{calls.push({sql:strings.join("?").trim(),values});return [{result:true}];};
 const sql={begin:async cb=>{const result=await cb(tx);calls.push("commit_wait");await barrier;calls.push("committed");return result;}};
 let resolved=false;const pending=createNotifyLkGateway(sql).health().then(r=>{resolved=true;return r;});
 await new Promise(r=>setImmediate(r));
 assert.equal(resolved,false);assert.equal(calls[0].sql,"set transaction read only");
 assert.equal(calls[3].values.length,0);assert.match(calls[3].sql,/session_user='notify_lk_worker'/);
 assert.match(calls[3].sql,/current_setting\('transaction_read_only'\)='on'/);
 assert.match(calls[3].sql,/has_any_column_privilege/);
 assert.doesNotMatch(calls[3].sql,/select app_private\.notify_lk_worker_|from app_private\./i);
 assert.equal(calls[4],"commit_wait");release();assert.equal(await pending,true);assert.equal(calls.at(-1),"committed");
});
test("health does not report success on lost commit or false result",async()=>{
 const bad={begin:async cb=>{await cb(async()=>[{result:true}]);throw Error("commit lost");}};
 await assert.rejects(createNotifyLkGateway(bad).health());
 const denied={begin:async cb=>cb(async()=>[{result:false}])};
 assert.equal(await createNotifyLkGateway(denied).health(),false);
});
