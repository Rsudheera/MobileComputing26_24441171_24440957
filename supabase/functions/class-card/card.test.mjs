import test from "node:test";
import assert from "node:assert/strict";
import {createHash} from "node:crypto";
import {qrMatrix} from "./qr.mjs";
import {renderHtml,renderPdf,UnsupportedPdfText} from "./render.mjs";
import {createHandler} from "./handler.mjs";
const token="0123456789abcdef".repeat(4),id="00000000-0000-4000-8000-000000000001";
const data={card_id:id,card_status:"ACTIVE",student_name:"A <script>",student_code:"S-01",class_name:"Math",teacher_names:["Teacher A","Teacher B"],payment_completion_date:"2026-12-16",period_start:"2026-12-01",period_end:"2027-01-01"};
test("QR dimensions, format, finder and variable payload",()=>{const m=qrMatrix(token);assert.equal(m.length,33);assert.ok(m.every(r=>r.length===33));assert.equal(m[0].slice(0,7).every(Boolean),true);assert.equal(m[25][8],true);assert.throws(()=>qrMatrix("x"));assert.notDeepEqual(qrMatrix("a".repeat(64)),m);});
test("required fields and escaping, PDF structure and no literal token",()=>{const d={...data,qr_token:token};const html=renderHtml(d);for(const label of ["Student Name","Student ID","Payment Completion Date","Class Name","Teacher Name","Attendance QR code"])assert.ok(html.includes(label));assert.ok(html.includes("A &lt;script&gt;"));assert.ok(!html.includes(token));assert.ok(!html.includes("<script>"));assert.throws(()=>renderHtml({...d,teacher_names:[]}));assert.throws(()=>renderPdf({...d,card_status:"REVOKED"}));assert.throws(()=>renderPdf({...d,student_name:"学生"}),UnsupportedPdfText);const pdf=new TextDecoder().decode(renderPdf(d));assert.ok(pdf.startsWith("%PDF-1.4"));assert.ok(pdf.endsWith("%%EOF\n"));assert.ok(!pdf.includes(token));const x=Number(pdf.match(/startxref\n(\d+)/)[1]);assert.equal(pdf.slice(x,x+4),"xref");});
const req=(body={institute_id:id,card_id:id,qr_token:token},auth="Bearer a.b.c")=>new Request("https://example.invalid",{method:"POST",headers:{"content-type":"application/json",authorization:auth},body:JSON.stringify(body)});
test("caller JWT, scoped token, PDF and HTML no-store",async()=>{const h=createHandler({baseUrl:"https://example.invalid",apiKey:"anon",fetchImpl:async(url,opt)=>{assert.ok(url.endsWith("/rpc/get_class_card_document"));assert.equal(opt.headers.authorization,"Bearer a.b.c");assert.equal(opt.headers.apikey,"anon");assert.deepEqual(JSON.parse(opt.body),{target_institute_id:id,target_card_id:id,raw_token:token});return Response.json(data);}});const r=await h(req());assert.equal(r.status,200);assert.match(r.headers.get("cache-control"),/no-store/);assert.match(r.headers.get("content-type"),/application\/pdf/);assert.equal((await h(req({institute_id:id,card_id:id,qr_token:token,format:"html"}))).status,200);});
test("invalid inputs do not call RPC; upstream error redacted",async()=>{let calls=0;const h=createHandler({baseUrl:"https://example.invalid",apiKey:"anon",fetchImpl:async()=>{calls++;return Response.json({code:"42501",message:token},{status:403});}});assert.equal((await h(req(undefined,"bad"))).status,401);assert.equal((await h(req({institute_id:id,card_id:id,qr_token:"bad"}))).status,400);assert.equal(calls,0);const r=await h(req());assert.equal(r.status,403);assert.ok(!(await r.text()).includes(token));});

test("independent QR reference matrix (Python qrcode, version 4-L byte mask 0)",()=>{
 assert.equal(createHash("sha256").update(qrMatrix(token).flat().map(x=>x?"1":"0").join("")).digest("hex"),"7fab6ba9596c769f241f0def4e7cd395361737698559c0b187d8fc7d583e7e31");
});
test("retrieve existing document without client token",async()=>{
 const h=createHandler({baseUrl:"https://example.invalid",apiKey:"anon",fetchImpl:async(url,opt)=>{
 assert.ok(url.endsWith("/rpc/get_recoverable_class_card_document"));assert.deepEqual(JSON.parse(opt.body),{target_institute_id:id,target_card_id:id});return Response.json({...data,qr_token:token});
 }});
 const r=await h(req({institute_id:id,card_id:id}));assert.equal(r.status,200);assert.match(r.headers.get("cache-control"),/no-store/);
});

test("optional branding, private logo and escaped address",()=>{
 const b={institute_name:"Synthetic Institute",subtitle:"<script>Brand</script>",accent_color:"#123456",display_address:"Test <Address>",logo_rgb:"112233".repeat(1024),revision:1};
 const d={...data,qr_token:token,branding:b};
 const h=renderHtml(d);assert.ok(h.includes("#123456")&&h.includes("Institute logo")&&h.includes("Test &lt;Address&gt;")&&h.includes("&lt;script&gt;Brand&lt;/script&gt;"));assert.ok(!h.includes("<script>"));
 const pdf=new TextDecoder().decode(renderPdf(d));assert.ok(pdf.startsWith("%PDF-1.4")&&pdf.includes("0.0667 0.1333 0.2000 rg")&&pdf.includes("54657374203c416464726573733e"));
 assert.throws(()=>renderHtml({...d,branding:{...b,accent_color:"url(evil)"}}));
});
