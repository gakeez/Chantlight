// Run with node export.mjs on macOS with Chrome installed. No npm dependencies.
import {spawn} from 'node:child_process';
import {mkdtemp,rm,writeFile} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {once} from 'node:events';
const profile=await mkdtemp(join(tmpdir(),'chantlight-posters-'));
const chrome=spawn(process.env.CHROME || '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',[
 '--headless=new','--remote-debugging-pipe','--disable-background-networking','--no-first-run','--no-default-browser-check','--hide-scrollbars','--disable-extensions','--user-data-dir='+profile,'about:blank'
],{stdio:['ignore','ignore','inherit','pipe','pipe']});
let seq=0, buf='', sessionId;
const pending=new Map();
chrome.stdio[4].setEncoding('utf8').on('data',chunk=>{
 const parts=(buf+chunk).split('\0');buf=parts.pop();
 for(const line of parts) {
  const msg=JSON.parse(line),req=pending.get(msg.id);
  if(!req)continue;
  pending.delete(msg.id);
  if(msg.error)req.reject(Error(msg.error.message));else req.resolve(msg.result);
 }
});
function call(method,params={},session=sessionId) {
 return new Promise((resolve,reject)=>{
  pending.set(++seq,{resolve,reject});
  chrome.stdio[3].write(JSON.stringify({id:seq,method,params,sessionId:session})+'\0');
 });
}
const timer=setTimeout(()=>{chrome.kill();throw Error('Chrome timeout')},45000);
try{
 const {targetId}=await call('Target.createTarget',{url:'about:blank'});
 ({sessionId}=await call('Target.attachToTarget',{targetId,flatten:true}));
 await call('Page.enable');
 for(const [layout,width,height] of [['landscape',800,450],['portrait',621,830]]){
  for(const lang of ['zh','en']){
   const url=new URL('index.html',import.meta.url);
   url.search=new URLSearchParams({layout,lang});
   await call('Emulation.setDeviceMetricsOverride',{width,height,deviceScaleFactor:2,mobile:false});
   await call('Page.navigate',{url:url.href});
   const ev=async(expression)=>(await call('Runtime.evaluate',{expression,awaitPromise:true,returnByValue:true})).result.value;
   for(let n=0;n<120;n++){
    if(await ev('location.href==='+JSON.stringify(url.href)+'&& document.readyState==="complete"'))break;
    await new Promise(resolve=>setTimeout(resolve,30));
   }
   const info=await ev(`(async()=>{
    await document.images[0].decode();await document.fonts.ready;
    await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)));
    const nodes=[...document.querySelectorAll("h1,h1 span,header,footer,p,figcaption,.pill,.pair,.screen")];
    return {overflow:nodes.filter(n=>{
     const box=n.getBoundingClientRect();
     return box.left<0||box.right>innerWidth+.1||box.bottom>innerHeight+.1||box.top<0||n.scrollWidth>n.clientWidth+1&&n.clientWidth>0;
    }).map(n=>n.className||n.tagName),foot:document.querySelector('footer').getBoundingClientRect().bottom,
    width:document.documentElement.scrollWidth, height:document.documentElement.scrollHeight,
    lines:[...document.querySelectorAll("h1,p")].map(n=>[n.clientWidth,n.scrollWidth])};
   })()`);
   console.log(layout,lang,JSON.stringify(info));
   if(!info)throw Error('Missing local assets');
   const {data}=await call('Page.captureScreenshot',{format:'png',captureBeyondViewport:false,fromSurface:true});
   const png=Buffer.from(data,'base64');
   if(png.readUInt32BE(16)!==width*2 || png.readUInt32BE(20)!==height*2)throw Error('Pixel dimensions');
   await writeFile(new URL('chantlight-v1.3-'+lang+'-'+layout+'.png',import.meta.url),png);
   if(info.overflow.length||info.height>height||info.width>width)process.exitCode=1;
  }
 }
} finally {
 clearTimeout(timer);
 if(chrome.exitCode===null){const closed=once(chrome,'exit');chrome.kill();await closed;}
 await rm(profile,{recursive:true,force:true});
}
