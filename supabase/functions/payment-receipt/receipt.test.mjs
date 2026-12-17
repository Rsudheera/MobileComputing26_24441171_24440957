import test from "node:test";
import assert from "node:assert/strict";
import { renderPdf, renderHtml, UnsupportedPdfText } from "./render.mjs";
import { createHandler } from "./handler.mjs";
const sample = {
  "schema_version": 1,
  "receipt_number": "RCPT-AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA",
  "institute": {
    "name": "Synthetic Tuition",
    "code": "DEMO"
  },
  "student": {
    "name": "Synthetic Student",
    "code": "ST-1"
  },
  "payment": {
    "currency": "LKR",
    "method": "CASH",
    "amount": "3200.00",
    "timezone": "Asia/Colombo",
    "collected_at_local": "2026-12-14 21:01:01"
  },
  "allocations": [
    {
      "class_name": "Mathematics (A)",
      "class_code": "MAT",
      "period_start": "2026-12-01",
      "period_end_inclusive": "2026-12-31",
      "amount": "1200.00"
    },
    {
      "class_name": "English",
      "class_code": "ENG",
      "period_start": "2026-12-01",
      "period_end_inclusive": "2026-12-31",
      "amount": "2000.00"
    }
  ],
  "directory_names": "CURRENT"
};
const uid = "11111111-1111-4111-8111-111111111111";
const good = { institute_id: uid, transaction_id: uid };
const req = (body=good, auth="Bearer a.b.c") => new Request("https://example.invalid/receipt",{method:"POST",headers:{"content-type":"application/json",...(auth?{authorization:auth}:{})},body:JSON.stringify(body)});
const valid = () => new Response(JSON.stringify(sample));
test("PDF signature, xref offsets, amounts and A4 media box",()=>{
 const pdf=Buffer.from(renderPdf(sample)).toString("ascii");
 assert.match(pdf,/^%PDF-1\.4/);assert.match(pdf,/\/MediaBox \[0 0 595 842\]/);
 const pos=Number(pdf.match(/startxref\n(\d+)/)[1]);assert.equal(pdf.slice(pos,pos+4),"xref");
 const entries=pdf.slice(pos).split("\n");const count=Number(entries[1].split(" ")[1]);
 for(let i=1;i<count;i++){const offset=Number(entries[2+i].slice(0,10));assert.equal(pdf.slice(offset,offset+String(i).length+6),i+" 0 obj");}
 assert.ok(pdf.includes(Buffer.from("TOTAL PAID: LKR 3200.00").toString("hex")));
 assert.ok(pdf.includes(Buffer.from(sample.receipt_number).toString("hex")));
});
test("50 allocations paginate and remain present",()=>{
 const a={...sample.allocations[0],class_name:"A".repeat(200),amount:"1.00"};
 const d={...sample,payment:{...sample.payment,amount:"50.00"},allocations:Array.from({length:50},()=>a)};
 const pdf=Buffer.from(renderPdf(d)).toString("ascii");
 assert.ok(Number(pdf.match(/\/Count (\d+)/)[1])>1);
 assert.equal(pdf.split(Buffer.from("Allocated: LKR 1.00").toString("hex")).length-1,50);
 assert.ok(pdf.includes(Buffer.from("TOTAL PAID: LKR 50.00").toString("hex")));
});
test("HTML escapes markup and preserves Unicode; PDF never silently corrupts names",()=>{
 const d={...sample,student:{name:"සිසු <script>alert(1)</script>",code:"X"}};
 assert.match(renderHtml(d),/සිසු &lt;script&gt;/);
 assert.doesNotMatch(renderHtml(d),/<script>/);
 assert.throws(()=>renderPdf(d),UnsupportedPdfText);
});
test("receipt total validated exactly in cents",()=>{
 assert.throws(()=>renderPdf({...sample,payment:{...sample.payment,amount:"3200.01"}}));
});
test("authorized PDF and HTML downloads forward caller JWT and never cache",async()=>{
 let calls=0;
 const handler=createHandler({baseUrl:"https://project.invalid",apiKey:"anon-test",fetchImpl:async(url,opts)=>{
  calls++;assert.equal(url,"https://project.invalid/rest/v1/rpc/get_payment_receipt_document");assert.equal(opts.headers.authorization,"Bearer a.b.c");assert.equal(opts.headers.apikey,"anon-test");assert.equal(JSON.parse(opts.body).target_institute_id,uid);return valid();
 }});
 let res=await handler(req());assert.equal(res.status,200);assert.equal(res.headers.get("content-type"),"application/pdf");assert.match(res.headers.get("content-disposition"),/\.pdf"$/);assert.match(res.headers.get("cache-control"),/no-store/);assert.match(Buffer.from(await res.arrayBuffer()).toString("ascii"),/^%PDF/);
 res=await handler(req({...good,format:"html"}));assert.equal(res.status,200);assert.match(res.headers.get("content-type"),/text\/html/);assert.match(await res.text(),/Total paid/);assert.equal(calls,2);
});
test("invalid request and missing auth do not call upstream",async()=>{
 const handler=createHandler({baseUrl:"https://project.invalid",apiKey:"anon-test",fetchImpl:()=>{throw new Error("Unexpected call");}});
 assert.equal((await handler(req(good,null))).status,401);
 assert.equal((await handler(req({...good,receipt_number:sample.receipt_number}))).status,400);
 assert.equal((await handler(req({...good,extra:"x"}))).status,400);
 assert.equal((await handler(req({...good,format:"x".repeat(3000)}))).status,400);
});
test("upstream permission, not-found and errors never leak payloads",async()=>{
 for(const [status,body,expected] of [[401,{},401],[403,{code:"42501",message:"secret"},403],[400,{code:"22023",details:"PAYMENT_NOT_FOUND",message:"secret"},404],[400,{code:"55000",details:"RECEIPT_LEDGER_INCONSISTENT"},409],[500,{message:"secret"},503]]){
  const handler=createHandler({baseUrl:"https://project.invalid",apiKey:"anon-test",fetchImpl:()=>new Response(JSON.stringify(body),{status})});
  const res=await handler(req());assert.equal(res.status,expected);assert.doesNotMatch(await res.text(),/secret/);
 }
});
test("unsupported PDF text returns explicit fallback status",async()=>{
 const handler=createHandler({baseUrl:"https://project.invalid",apiKey:"anon-test",fetchImpl:()=>new Response(JSON.stringify({...sample,student:{name:"සිසු",code:"X"}}))});
 const res=await handler(req());assert.equal(res.status,422);assert.equal((await res.json()).code,"PDF_TEXT_UNSUPPORTED_USE_HTML");
});

test("optional branding, private logo and escaped address",()=>{
 const b={institute_name:"Synthetic Institute",subtitle:"<script>Brand</script>",accent_color:"#123456",display_address:"Test <Address>",logo_rgb:"112233".repeat(1024),revision:1};
 const d={...sample,branding:b};
 const h=renderHtml(d);assert.ok(h.includes("#123456")&&h.includes("Institute logo")&&h.includes("Test &lt;Address&gt;")&&h.includes("&lt;script&gt;Brand&lt;/script&gt;"));assert.ok(!h.includes("<script>"));
 const pdf=new TextDecoder().decode(renderPdf(d));assert.ok(pdf.startsWith("%PDF-1.4")&&pdf.includes("0.0667 0.1333 0.2000 rg")&&pdf.includes("54657374203c416464726573733e"));
 assert.throws(()=>renderHtml({...d,branding:{...b,accent_color:"url(evil)"}}));
});
