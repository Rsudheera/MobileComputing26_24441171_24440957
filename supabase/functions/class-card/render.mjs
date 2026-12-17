import {branding,htmlLogo,pdfLogo,pdfAccent} from "../_shared/document-branding.mjs";
import {qrMatrix} from "./qr.mjs";
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const date=/^\d{4}-\d{2}-\d{2}$/;
const valid=s=>typeof s==="string"&&s.trim().length>0&&s.length<=200&&!/[\u0000-\u001f\u007f-\u009f]/u.test(s);
const esc=s=>s.replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
function fields(d){
 if(!d||!uuid.test(d.card_id??"")||d.card_status!=="ACTIVE"||!valid(d.student_name)||!valid(d.student_code)||!valid(d.class_name)||!date.test(d.payment_completion_date??"")||!date.test(d.period_start??"")||!date.test(d.period_end??"")||d.period_end<=d.period_start||!Array.isArray(d.teacher_names)||!d.teacher_names.length||d.teacher_names.length>20||!d.teacher_names.every(valid))throw new Error("Incomplete card");
 const b=branding(d.branding);
 return [...(b.institute_name?[["Institute",b.institute_name]]:[]),...(b.subtitle?[["",b.subtitle]]:[]),...(b.display_address?[["Address",b.display_address]]:[]),["Student Name",d.student_name],["Student ID",d.student_code],["Payment Completion Date",d.payment_completion_date],["Class Name",d.class_name],["Teacher Name",d.teacher_names.join(", ")],["Coverage (end exclusive)",d.period_start+" to "+d.period_end]];
}
export function renderHtml(d){
 const f=fields(d),m=qrMatrix(d.qr_token),b=branding(d.branding);let path="";m.forEach((row,y)=>row.forEach((v,x)=>{if(v)path+="M"+(x+4)+" "+(y+4)+"h1v1h-1z";}));
 return '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src \x27none\x27; style-src \x27unsafe-inline\x27; base-uri \x27none\x27; form-action \x27none\x27"><title>Class card</title><style>@page{size:A4;margin:15mm}body{font:16px system-ui,sans-serif;color:#142d45;margin:20px}article{max-width:480px;border:2px solid #142d45;border-radius:12px;padding:20px;break-inside:avoid;overflow-wrap:anywhere}h1{margin:0 0 12px}dt{font-weight:bold;margin-top:9px}dd{margin:2px 0}svg{display:block;width:164px;height:164px;margin:12px auto}footer{font-size:12px;text-align:center}</style></head><body><article style="border-color:'+b.accent_color+'">'+htmlLogo(b)+'<h1>Class card</h1><dl>'+f.map(([k,v])=>"<dt>"+esc(k)+"</dt><dd>"+esc(v)+"</dd>").join("")+'</dl><svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 41 41" shape-rendering="crispEdges" role="img" aria-label="Attendance QR code"><rect width="41" height="41" fill="white"/><path fill="black" d="'+path+'"/></svg><footer>Keep this card private. Validity is checked at each session.</footer></article></body></html>';
}
export class UnsupportedPdfText extends Error{}
export function renderPdf(d){
 const f=fields(d),m=qrMatrix(d.qr_token),lines=[],b=branding(d.branding);
 const hex=s=>{if(!/^[\x20-\x7e]*$/.test(s))throw new UnsupportedPdfText();return Array.from(s,c=>c.charCodeAt(0).toString(16).padStart(2,"0")).join("");};
 const draw=(s,x,y,size)=>"BT /F1 "+size+" Tf 1 0 0 1 "+x+" "+y+" Tm <"+hex(s)+"> Tj ET\n";
 for(const [label,value] of f){lines.push(label+":");for(let i=0;i<value.length;i+=65)lines.push(value.slice(i,i+65));}
 // One page; grow page height for long teacher lists instead of truncating names.
 const height=Math.max(480,260+lines.length*14+(b.logo_rgb?60:0)),w=430;
 let stream=draw("CLASS CARD",24,height-32,18);
 let y=height-58;stream+=pdfAccent(b)+"24 "+(height-43)+" m 406 "+(height-43)+" l S\n";if(b.logo_rgb){stream+=pdfLogo(b,24,y-48);y-=60;}for(const line of lines){stream+=draw(line,24,y,10);y-=14;}
 stream+="1 g 132 38 164 164 re f\n0 g\n";
 m.forEach((row,j)=>row.forEach((v,i)=>{if(v)stream+=(132+(i+4)*4)+" "+(38+(36-j)*4)+" 4 4 re f\n";}));
 stream+=draw("Keep private. Session validity is checked at scan.",24,20,10);
 const o=["<< /Type /Catalog /Pages 2 0 R >>","<< /Type /Pages /Kids [3 0 R] /Count 1 >>","<< /Type /Page /Parent 2 0 R /MediaBox [0 0 "+w+" "+height+"] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>","<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>","<< /Length "+stream.length+" >>\nstream\n"+stream+"endstream"];
 let out="%PDF-1.4\n",offset=[0];o.forEach((s,i)=>{offset.push(out.length);out+=(i+1)+" 0 obj\n"+s+"\nendobj\n";});const x=out.length;out+="xref\n0 6\n0000000000 65535 f \n"+offset.slice(1).map(n=>String(n).padStart(10,"0")+" 00000 n \n").join("")+"trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n"+x+"\n%%EOF\n";
 return new TextEncoder().encode(out);
}
