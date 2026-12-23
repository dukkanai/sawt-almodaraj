import { createServer } from 'node:http';
import { readFileSync, writeFileSync, renameSync } from 'node:fs';
import { makeRooms } from './room.mjs';
const path=process.env.STATE_FILE||'room-state.json';
let rooms=Object.create(null);
try { Object.assign(rooms,JSON.parse(readFileSync(path,'utf8'))); } catch(e) { if(e.code!=='ENOENT')throw e; }
const app=makeRooms({rooms,persist:data=>{writeFileSync(path+'.tmp',JSON.stringify(data),{mode:0o600});renameSync(path+'.tmp',path);}});
const reply=(res,status,obj)=>{res.writeHead(status,{'content-type':'application/json; charset=utf-8','cache-control':'no-store'});res.end(JSON.stringify(obj));};
const server=createServer(async(req,res)=>{
 try {
   const url=new URL(req.url,'http://localhost');
   if(req.method==='GET'&&url.pathname==='/health')return reply(res,200,{ok:true,mode:'simulation'});
   const match=url.pathname.match(/^\/rooms(?:\/([0-9A-F]{10})(?:\/(join|start|pick))?)?$/u);
   if(!match)return reply(res,404,{code:'not_found'});
   const [,code,action]=match, token=req.headers.authorization?.startsWith('Bearer ')?req.headers.authorization.slice(7):null;
   if(req.method==='GET'&&code&&!action)return reply(res,200,app.get(code,token));
   if(req.method!=='POST')return reply(res,405,{code:'method_not_allowed'});
   let raw='';
   for await(const chunk of req){raw+=chunk;if(raw.length>2048)return reply(res,413,{code:'too_large'});}
   const body=raw?JSON.parse(raw):{};
   if(!code)return reply(res,201,app.create(body.name));
   if(action==='join')return reply(res,200,app.join(code,body.name));
   if(action==='start')return reply(res,200,app.start(code,token));
   if(action==='pick')return reply(res,200,app.pick(code,token,body.choice));
   return reply(res,404,{code:'not_found'});
 }catch(e){return reply(res,e.status||(e instanceof SyntaxError?400:500),{code:e.code&&e.status?e.code:'request_failed'});}
});
server.requestTimeout=12000;
server.listen(Number(process.env.PORT||8787),process.env.HOST||'127.0.0.1',()=>console.log('Simulation ready'));
