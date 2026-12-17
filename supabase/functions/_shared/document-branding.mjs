// Bounded 32x32 RGB raster: no URLs, files, SVG input, decompression or untrusted PDF syntax.
export function branding(value){
 if(value===undefined||value===null)return {accent_color:"#142d45",subtitle:null,display_address:null,logo_rgb:null,institute_name:null};
 const text=(s,n)=>s===null||(typeof s==="string"&&s.length>0&&s.length<=n&&!/[\u0000-\u001f\u007f-\u009f]/u.test(s));
 if(typeof value!=="object"||!/^#[0-9a-f]{6}$/.test(value.accent_color??"")||!text(value.subtitle,80)||!text(value.display_address,300)||!text(value.institute_name,500)||!(value.logo_rgb===null||(typeof value.logo_rgb==="string"&&/^[0-9a-f]{6144}$/.test(value.logo_rgb))))throw new Error("Invalid branding");
 return value;
}
function runs(rgb,fn){
 if(!rgb)return "";
 let out="";
 for(let y=0;y<32;y++)for(let x=0;x<32;){const color=rgb.slice((y*32+x)*6,(y*32+x)*6+6);let end=x+1;while(end<32&&rgb.slice((y*32+end)*6,(y*32+end)*6+6)===color)end++;out+=fn(x,y,end-x,color);x=end;}
 return out;
}
export function htmlLogo(b){
 if(!b.logo_rgb)return "";
 return '<svg xmlns="http://www.w3.org/2000/svg" role="img" aria-label="Institute logo" viewBox="0 0 32 32" style="width:64px;height:64px;display:block;margin:0 0 8px" shape-rendering="crispEdges">'+runs(b.logo_rgb,(x,y,w,c)=>'<rect x="'+x+'" y="'+y+'" width="'+w+'" height="1" fill="#'+c+'"/>')+'</svg>';
}
const rgb=c=>[0,2,4].map(i=>(parseInt(c.slice(i,i+2),16)/255).toFixed(4)).join(" ");
export function pdfLogo(b,x,y,size=48){
 if(!b.logo_rgb)return "";
 const u=size/32;return "q\n"+runs(b.logo_rgb,(a,z,w,c)=>rgb(c)+" rg "+(x+a*u)+" "+(y+(31-z)*u)+" "+(w*u)+" "+u+" re f\n")+"Q\n";
}
export function pdfAccent(b){return rgb(b.accent_color.slice(1))+" RG\n";}
