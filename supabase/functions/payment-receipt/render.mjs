import {branding,htmlLogo,pdfLogo,pdfAccent} from "../_shared/document-branding.mjs";
// Pure dependency-free PDF/HTML renderer; no network or file access.
function cents(s){if(typeof s!=="string"||!/^\d{1,12}\.\d{2}$/.test(s))throw new Error("Invalid amount");return BigInt(s.replace(".",""));}

function validateReceipt(d){
 const str=(s,max=500)=>typeof s==="string"&&s.length>0&&s.length<=max&&!/[\u0000-\u001f\u007f-\u009f]/u.test(s);
 if(!d||d.schema_version!==1||!/^RCPT-[0-9A-F]{32}$/.test(d.receipt_number??"")||!str(d.institute?.name)||!str(d.institute?.code)||!str(d.student?.name)||!str(d.student?.code)||d.payment?.currency!=="LKR"||d.payment?.method!=="CASH"||!str(d.payment?.timezone,100)||!/^\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}$/.test(d.payment?.collected_at_local??"")||d.directory_names!=="CURRENT"||!Array.isArray(d.allocations)||d.allocations.length<1||d.allocations.length>50)throw new Error("Invalid receipt data");
 let total=0n;
 for(const a of d.allocations){if(!str(a.class_name)||!str(a.class_code)||!/^\d{4}-\d{2}-\d{2}$/.test(a.period_start??"")||!/^\d{4}-\d{2}-\d{2}$/.test(a.period_end_inclusive??"")||a.period_end_inclusive<a.period_start)throw new Error("Invalid allocation");const amount=cents(a.amount);if(amount<=0n)throw new Error("Invalid allocation amount");total+=amount;}
 if(total!==cents(d.payment.amount))throw new Error("Receipt total mismatch");
 return d;
}

function escapeHtml(s){return String(s).replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));}

function renderHtml(data){
 const d=validateReceipt(data),e=escapeHtml,b=branding(d.branding);
 return '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>'+e(d.receipt_number)+'</title><style>@page{size:A4;margin:16mm}body{font:14px system-ui,sans-serif;color:#182c40;max-width:760px;margin:24px auto;padding:16px;overflow-wrap:anywhere}h1{font-size:24px;margin:0}h2{font-size:18px}header{border-bottom:3px solid #182c40;padding-bottom:14px}dl{display:grid;grid-template-columns:120px 1fr;gap:8px}dt{font-weight:600}dd{margin:0}table{border-collapse:collapse;width:100%}th,td{text-align:left;padding:8px;border-bottom:1px solid #cbd5e1}th:last-child,td:last-child{text-align:right;white-space:nowrap}tr{break-inside:avoid}thead{display:table-header-group}.total{font-weight:bold;font-size:18px;text-align:right}footer{font-size:12px;color:#475569}@media print{body{margin:0;padding:0}header{break-after:avoid}}</style></head><body><header style="border-color:'+b.accent_color+'">'+htmlLogo(b)+'<h1>Payment receipt</h1><h2>'+e(d.institute.name)+'</h2><p>Institute code: '+e(d.institute.code)+'</p>'+(b.subtitle?'<p>'+e(b.subtitle)+'</p>':'')+(b.display_address?'<p>'+e(b.display_address)+'</p>':'')+'</header><dl><dt>Receipt</dt><dd>'+e(d.receipt_number)+'</dd><dt>Student</dt><dd>'+e(d.student.name)+'</dd><dt>Student ID</dt><dd>'+e(d.student.code)+'</dd><dt>Collected</dt><dd>'+e(d.payment.collected_at_local)+' ('+e(d.payment.timezone)+')</dd><dt>Method</dt><dd>Cash</dd></dl><table><thead><tr><th scope="col">Class / code</th><th scope="col">Fee period (inclusive)</th><th scope="col">LKR</th></tr></thead><tbody>'+d.allocations.map(a=>'<tr><td>'+e(a.class_name)+'<br>'+e(a.class_code)+'</td><td>'+e(a.period_start)+' to '+e(a.period_end_inclusive)+'</td><td>'+e(a.amount)+'</td></tr>').join('')+'</tbody></table><p class="total">Total paid: LKR '+e(d.payment.amount)+'</p><footer>Recorded cash payment. Student, class and institute names reflect the current directory. Receipt does not confirm SMS delivery.</footer></body></html>';
}

class UnsupportedPdfText extends Error {}

function pdfHex(value){
 const cp="€\u0081‚ƒ„…†‡ˆ‰Š‹Œ\u008dŽ\u008f\u0090‘’“”•–—˜™š›œ\u009džŸ";
 let result="";
 for(const ch of value){let n=ch.codePointAt(0);if(n>=32&&n<=126||n>=160&&n<=255){}else{const i=cp.indexOf(ch);if(i<0||n>=127&&n<=159)throw new UnsupportedPdfText("Use printable HTML for these characters");n=128+i;}result+=n.toString(16).padStart(2,"0");}return result;
}

function renderPdf(data){
 const d=validateReceipt(data),b=branding(d.branding);
 const pages=[];let commands=[],y=0;
 const text=(s,x,yy,size=11,bold=false)=>commands.push("BT /"+(bold?"F2":"F1")+" "+size+" Tf 1 0 0 1 "+x+" "+yy+" Tm <"+pdfHex(s)+"> Tj ET\n");
 const line=yy=>commands.push("0.75 w 0.75 0.80 0.85 RG 42 "+yy+" m 553 "+yy+" l S\n");
 const wrap=(s,max=40)=>{const chars=Array.from(s);const out=[];while(chars.length){let n=Math.min(chars.length,max);if(n<chars.length){const j=chars.slice(0,n).lastIndexOf(" ");if(j>max/2)n=j;}out.push(chars.splice(0,n).join(""));while(chars[0]===" ")chars.shift();}return out.length?out:[""];};
 const page=()=>{if(commands.length)pages.push(commands.join(""));commands=[];text("PAYMENT RECEIPT",42,800,18,true);text(d.receipt_number,42,775,11,true);line(763);y=743;};
 const ensure=h=>{if(y-h<70)page();};
 const block=(label,value)=>{for(const s of wrap(label+": "+value)){ensure(18);text(s,42,y);y-=17;}};
 page();commands.push(pdfAccent(b),'42 752 m 553 752 l S\n');if(b.logo_rgb){commands.push(pdfLogo(b,42,y-48));y-=60;}block("Institute",d.institute.name);block("Institute code",d.institute.code);if(b.subtitle)block("",b.subtitle);if(b.display_address)block("Address",b.display_address);block("Student",d.student.name);block("Student ID",d.student.code);block("Collected",d.payment.collected_at_local+" ("+d.payment.timezone+")");block("Method","Cash");y-=10;
 for(let i=0;i<d.allocations.length;i++){const a=d.allocations[i],ls=wrap((i+1)+". "+a.class_name+" / "+a.class_code);if(ls.length*16+49<=650)ensure(ls.length*16+49);for(const s of ls){ensure(18);text(s,42,y,11,true);y-=16;}ensure(48);text("Period: "+a.period_start+" to "+a.period_end_inclusive,42,y,10);y-=17;text("Allocated: LKR "+a.amount,42,y,11);y-=14;line(y);y-=18;}
 ensure(70);text("TOTAL PAID: LKR "+d.payment.amount,42,y,14,true);y-=25;for(const s of wrap("Directory names are current. This receipt does not confirm SMS delivery.",48)){ensure(15);text(s,42,y,10);y-=14;}
 pages.push(commands.join(""));
 const objects=["<< /Type /Catalog /Pages 2 0 R >>","", "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>","<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold /Encoding /WinAnsiEncoding >>"];
 const ids=[];
 pages.forEach((p,i)=>{const id=objects.length+1;ids.push(id+" 0 R");const footer="BT /F1 10 Tf 1 0 0 1 42 38 Tm <"+pdfHex("Page "+(i+1)+" of "+pages.length)+"> Tj ET\n";const content=p+footer;objects.push("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R /F2 4 0 R >> >> /Contents "+(id+1)+" 0 R >>","<< /Length "+content.length+" >>\nstream\n"+content+"endstream");});
 objects[1]="<< /Type /Pages /Kids ["+ids.join(" ")+"] /Count "+pages.length+" >>";
 let out="%PDF-1.4\n";const offsets=[0];objects.forEach((obj,i)=>{offsets.push(out.length);out+=(i+1)+" 0 obj\n"+obj+"\nendobj\n";});const xref=out.length;out+="xref\n0 "+offsets.length+"\n0000000000 65535 f \n"+offsets.slice(1).map(n=>String(n).padStart(10,"0")+" 00000 n \n").join("")+"trailer\n<< /Size "+offsets.length+" /Root 1 0 R >>\nstartxref\n"+xref+"\n%%EOF\n";
 // All variable text is hex-encoded; document syntax is strictly ASCII.
 return Uint8Array.from(out,c=>c.charCodeAt(0));
}
export { validateReceipt, renderHtml, renderPdf, UnsupportedPdfText };
