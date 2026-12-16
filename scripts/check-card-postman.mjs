import fs from "node:fs";
import assert from "node:assert/strict";
const names=["card-04-secure-delivery","card-02-class-card-lifecycle","card-03-qr-validation","att-02-card-attendance","att-03-manual-attendance"];
for(const name of names){
 const j=JSON.parse(fs.readFileSync("supabase/tests/postman/"+name+".postman_collection.json","utf8"));
 assert.equal(j.info.schema,"https://schema.getpostman.com/json/collection/v2.1.0/collection.json");
 assert.ok(j.item.length>0);const seen=new Set();
 for(const item of j.item){assert.ok(item.name&&!seen.has(item.name),name+": duplicate request");seen.add(item.name);assert.ok(item.request.url&&item.request.method);assert.ok(!item.request.header.some(h=>h.key.toLowerCase()==="authorization"),"Persisted authorization");const raw=item.request.body?.raw?.trim();if(raw?.startsWith("{")&&!raw.startsWith("{{"))JSON.parse(raw);}
 for(const node of [j,...j.item])for(const ev of node.event??[])new Function(ev.script.exec.join("\n"));
 console.log(name+": "+j.item.length+" requests; JSON and scripts valid");
}
