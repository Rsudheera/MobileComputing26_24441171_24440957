import {renderHtml,renderPdf,UnsupportedPdfText} from "./render.mjs";
const uuid=/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const headers={"Cache-Control":"private, no-store, max-age=0","Pragma":"no-cache","X-Content-Type-Options":"nosniff","Referrer-Policy":"no-referrer","Access-Control-Allow-Origin":"*","Access-Control-Allow-Methods":"POST, OPTIONS","Access-Control-Allow-Headers":"authorization, apikey, content-type, x-client-info","Access-Control-Expose-Headers":"Content-Disposition, Content-Type"};
const err=(status,code)=>new Response(JSON.stringify({code}),{status,headers:{...headers,"Content-Type":"application/json"}});
async function parse(req){
 if(!req.headers.get("content-type")?.toLowerCase().startsWith("application/json")||!req.body)throw new Error();
 const reader=req.body.getReader(),parts=[];let size=0;
 try{while(true){const {done,value}=await reader.read();if(done)break;size+=value.length;if(size>2048){await reader.cancel();throw new Error();}parts.push(value);}}finally{reader.releaseLock();}
 const bytes=new Uint8Array(size);let i=0;for(const p of parts){bytes.set(p,i);i+=p.length;}return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
}
export function createHandler({baseUrl,apiKey,fetchImpl=fetch}){
 return async req=>{
 if(req.method==="OPTIONS")return new Response(null,{status:204,headers});
 if(req.method!=="POST")return err(405,"METHOD_NOT_ALLOWED");
 const auth=req.headers.get("authorization");
 if(!auth||auth.length>8192||!/^Bearer [A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/i.test(auth))return err(401,"AUTH_REQUIRED");
 let b;try{b=await parse(req);}catch{return err(400,"INVALID_REQUEST");}
 if(!b||typeof b!=="object"||Array.isArray(b)||Object.keys(b).some(k=>!["institute_id","card_id","qr_token","format"].includes(k))||typeof b.institute_id!=="string"||!uuid.test(b.institute_id)||typeof b.card_id!=="string"||!uuid.test(b.card_id)||!(b.qr_token===undefined||(typeof b.qr_token==="string"&&/^[0-9a-f]{64}$/.test(b.qr_token)))||!(b.format===undefined||["pdf","html"].includes(b.format)))return err(400,"INVALID_REQUEST");
 if(!baseUrl||!apiKey)return err(503,"CARD_UNAVAILABLE");
 let r;try{r=await fetchImpl(baseUrl.replace(/\/$/,"")+"/rest/v1/rpc/"+(b.qr_token===undefined?"get_recoverable_class_card_document":"get_class_card_document"),{method:"POST",redirect:"error",signal:AbortSignal.timeout(10000),headers:{authorization:auth,apikey:apiKey,"content-type":"application/json",accept:"application/json"},body:JSON.stringify({target_institute_id:b.institute_id,target_card_id:b.card_id,...(b.qr_token===undefined?{}:{raw_token:b.qr_token})})});}catch{return err(503,"CARD_UNAVAILABLE");}
 if(!r.ok){let e={};try{e=(await r.json())??{};}catch{}if(r.status===401)return err(401,"AUTH_REQUIRED");if(r.status===403||e.code==="42501")return err(403,"ACCESS_DENIED");if(e.details==="CARD_NOT_FOUND")return err(404,"CARD_NOT_FOUND");if(["CARD_NOT_ACTIVE","CARD_COVERAGE_INACTIVE","CARD_PAYMENT_REQUIRED","CARD_DOCUMENT_INCOMPLETE","CARD_TOKEN_UNRECOVERABLE"].includes(e.details))return err(409,e.details);if(e.code==="22023")return err(400,"INVALID_REQUEST");return err(503,"CARD_UNAVAILABLE");}
 try{const d=await r.json();if(d.card_id!==b.card_id.toLowerCase())throw new Error();const html=b.format==="html",data={...d,qr_token:b.qr_token??d.qr_token};return new Response(html?renderHtml(data):renderPdf(data),{headers:{...headers,"Content-Type":html?"text/html; charset=utf-8":"application/pdf","Content-Disposition":'attachment; filename="class-card-'+d.card_id+(html?'.html"':'.pdf"'),"Content-Security-Policy":"default-src 'none'; style-src 'unsafe-inline'; sandbox; base-uri 'none'; form-action 'none'"}});}catch(e){return e instanceof UnsupportedPdfText?err(422,"PDF_TEXT_UNSUPPORTED_USE_HTML"):err(503,"CARD_UNAVAILABLE");}
 };
}
