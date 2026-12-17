import fs from "node:fs";
import assert from "node:assert/strict";
const j=JSON.parse(fs.readFileSync("supabase/tests/postman/ins-03-institute-settings.postman_collection.json","utf8"));
assert.equal(j.info.schema,"https://schema.getpostman.com/json/collection/v2.1.0/collection.json");
const seen=new Set();for(const item of j.item){assert.ok(item.name&&!seen.has(item.name));seen.add(item.name);assert.ok(item.request.url&&item.request.method);assert.ok(!item.request.header.some(h=>h.key.toLowerCase()==="authorization"));const raw=item.request.body?.raw?.trim();if(raw?.startsWith("{")&&!raw.startsWith("{{"))JSON.parse(raw);}
for(const node of [j,...j.item])for(const ev of node.event??[])new Function(ev.script.exec.join("\n"));
console.log("INS-03: "+j.item.length+" requests, JSON and scripts valid");
