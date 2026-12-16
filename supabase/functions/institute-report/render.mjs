// English PDF and UTF-8 CSV, no external dependencies. Report rows are server-projected.
export class UnsupportedPdfText extends Error {}
function validate(d){
 if(!d||d.schema_version!==1||!["COLLECTIONS","BALANCES","ATTENDANCE"].includes(d.report_kind)||!d.institute||typeof d.institute.name!=="string"||typeof d.definition!=="string"||!Array.isArray(d.columns)||!d.columns.length||d.columns.length>20||new Set(d.columns).size!==d.columns.length||!Array.isArray(d.items)||d.items.length>500||d.row_count!==d.items.length||d.has_more!==false||!d.summary||!d.filters)throw new Error("Invalid report");
 const scalar=v=>v===null||["string","number","boolean"].includes(typeof v);
 if(d.columns.some(k=>typeof k!=="string"||!/^[a-z_]+$/.test(k))||d.items.some(x=>!x||d.columns.some(k=>!Object.hasOwn(x,k)||!scalar(x[k])||String(x[k]).length>1000))||Object.values(d.summary).some(v=>!scalar(v))||Object.values(d.filters).some(v=>!scalar(v)))throw new Error("Invalid report rows");
 return d;
}
const label=k=>k.replaceAll("_"," ");
function metadata(d){return [["Report",d.report_kind],["Institute",d.institute.name],["Institute code",d.institute.code],["Timezone",d.timezone],["Generated at",d.generated_at],["From date (inclusive)",d.from_date],["To date (exclusive)",d.to_date_exclusive],["Currency",d.currency],["Definition",d.definition],...Object.entries(d.filters).map(([k,v])=>["Filter "+label(k),v??"All"]),...Object.entries(d.summary).map(([k,v])=>["Total "+label(k),v??"N/A"])];}
function csvCell(v){let s=v==null?"":String(v);if(/^[\s\u0000-\u001f]*[=+\-@]/.test(s)||/^[\t\r\n]/.test(s))s="'"+s;return '"'+s.replaceAll('"','""')+'"';}
export function renderCsv(data){const d=validate(data);return [...metadata(d),[],d.columns,...d.items.map(x=>d.columns.map(k=>x[k]))].map(row=>row.map(csvCell).join(",")).join("\r\n")+"\r\n";}
function hex(s){let out="";for(const ch of s){const n=ch.codePointAt(0);if(n<32||n>126)throw new UnsupportedPdfText("Use CSV for non-English characters");out+=n.toString(16).padStart(2,"0");}return out;}
export function renderPdf(data){const d=validate(data),pages=[];let commands=[],y=0;
 const text=(s,x,yy,size=10)=>commands.push("BT /F1 "+size+" Tf 1 0 0 1 "+x+" "+yy+" Tm <"+hex(s)+"> Tj ET\n");
 const page=()=>{if(commands.length)pages.push(commands.join(""));commands=[];text("TUITION REPORT - "+d.report_kind,42,800,15);y=770;};
 function block(value){const s=String(value??"N/A").replace(/[\r\n\t]/g," ");const chars=Array.from(s);if(!chars.length)chars.push(" ");while(chars.length){if(y<65)page();text(chars.splice(0,75).join(""),42,y);y-=15;}}
 page();for(const [k,v] of metadata(d))block(k+": "+(v??"N/A"));for(let i=0;i<d.items.length;i++){if(y<110)page();y-=8;block("Row "+(i+1));for(const k of d.columns)block(label(k)+": "+(d.items[i][k]??"N/A"));}if(!d.items.length)block("No matching records.");pages.push(commands.join(""));
 const objects=["<< /Type /Catalog /Pages 2 0 R >>","","<< /Type /Font /Subtype /Type1 /BaseFont /Courier >>"],ids=[];
 pages.forEach((p,i)=>{const id=objects.length+1;ids.push(id+" 0 R");const content=p+"BT /F1 9 Tf 1 0 0 1 42 35 Tm <"+hex("Page "+(i+1)+" of "+pages.length)+"> Tj ET\n";objects.push("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 3 0 R >> >> /Contents "+(id+1)+" 0 R >>","<< /Length "+content.length+" >>\nstream\n"+content+"endstream");});
 objects[1]="<< /Type /Pages /Kids ["+ids.join(" ")+"] /Count "+pages.length+" >>";let out="%PDF-1.4\n";const offsets=[0];objects.forEach((o,i)=>{offsets.push(out.length);out+=(i+1)+" 0 obj\n"+o+"\nendobj\n";});const xref=out.length;out+="xref\n0 "+offsets.length+"\n0000000000 65535 f \n"+offsets.slice(1).map(n=>String(n).padStart(10,"0")+" 00000 n \n").join("")+"trailer\n<< /Size "+offsets.length+" /Root 1 0 R >>\nstartxref\n"+xref+"\n%%EOF\n";return Uint8Array.from(out,c=>c.charCodeAt(0));
}
