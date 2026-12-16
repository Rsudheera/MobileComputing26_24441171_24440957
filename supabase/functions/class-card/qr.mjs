// QR Model 2 version 4-L, byte mode, fixed mask 0. 80 data + 20 ECC codewords.
export function qrMatrix(token) {
 if(typeof token!=="string"||!/^[0-9a-f]{64}$/.test(token))throw new Error("Invalid token");
 const bits=[],put=(v,n)=>{for(let i=n-1;i>=0;i--)bits.push((v>>>i)&1);};
 put(4,4);put(64,8);for(const c of token)put(c.charCodeAt(0),8);put(0,4);
 while(bits.length%8)bits.push(0);
 const data=[];for(let i=0;i<bits.length;i+=8)data.push(bits.slice(i,i+8).reduce((a,b)=>a*2+b,0));
 for(let i=0;data.length<80;i++)data.push(i%2?17:236);
 const mul=(a,b)=>{let z=0;while(b){if(b&1)z^=a;b>>>=1;a<<=1;if(a&256)a^=285;}return z;};
 let g=[1],root=1;
 for(let i=0;i<20;i++){const h=Array(g.length+1).fill(0);g.forEach((v,j)=>{h[j]^=v;h[j+1]^=mul(v,root);});g=h;root=mul(root,2);}
 const rem=[...data,...Array(20).fill(0)];
 for(let i=0;i<80;i++){const k=rem[i];for(let j=0;j<g.length;j++)rem[i+j]^=mul(g[j],k);}
 const words=[...data,...rem.slice(80)],n=33,m=Array.from({length:n},()=>Array(n).fill(null));
 const set=(x,y,v)=>{if(x>=0&&y>=0&&x<n&&y<n)m[y][x]=Boolean(v);};
 for(const [cx,cy] of [[3,3],[29,3],[3,29]])for(let dy=-4;dy<=4;dy++)for(let dx=-4;dx<=4;dx++){const d=Math.max(Math.abs(dx),Math.abs(dy));set(cx+dx,cy+dy,d!==2&&d!==4);}
 for(let i=8;i<n-8;i++){set(i,6,i%2===0);set(6,i,i%2===0);}
 for(let dy=-2;dy<=2;dy++)for(let dx=-2;dx<=2;dx++)set(26+dx,26+dy,Math.max(Math.abs(dx),Math.abs(dy))!==1);
 const f=0x77c4,bit=i=>(f>>>i)&1;
 for(let i=0;i<=5;i++)set(8,i,bit(i));set(8,7,bit(6));set(8,8,bit(7));set(7,8,bit(8));
 for(let i=9;i<15;i++)set(14-i,8,bit(i));
 for(let i=0;i<8;i++)set(n-1-i,8,bit(i));
 for(let i=8;i<15;i++)set(8,n-15+i,bit(i));set(8,n-8,true);
 let k=0;for(let right=n-1;right>=1;right-=2){if(right===6)right=5;for(let v=0;v<n;v++){const y=((right+1)&2)===0?n-1-v:v;for(let j=0;j<2;j++){const x=right-j;if(m[y][x]!==null)continue;const b=k<words.length*8?((words[k>>>3]>>>(7-(k&7)))&1):0;set(x,y,b^((x+y)%2===0?1:0));k++;}}}
 if(k!==807||m.some(r=>r.some(v=>v===null)))throw new Error("QR layout mismatch");
 return m;
}
