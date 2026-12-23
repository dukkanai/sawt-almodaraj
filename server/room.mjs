import { randomBytes } from 'node:crypto';
export const options = ['defence', 'midfield', 'attack', 'none'];
const secret = () => randomBytes(32).toString('base64url');
function fail(status, code) { throw Object.assign(new Error(code), {status, code}); }
export function makeRooms({rooms=Object.create(null), now=Date.now, persist=()=>{}, limit=200}={}) {
  const phase = r => !r.start ? 'waiting' : now() < r.closeAt ? 'open' : now() < r.resultAt ? 'revealed' : 'settled';
  function member(code, token) {
    const r=rooms[code]; const p=r?.players.find(x=>x.token===token);
    if(!p) fail(404,'room_not_found'); return [r,p];
  }
  const snapshot=(r,p)=> {
    const state=phase(r), show=state==='revealed'||state==='settled';
    return {code:r.code,phase:state,serverTime:now(),closeAt:r.closeAt??null,resultAt:r.resultAt??null,host:r.players[0].id===p.id,
      answered:r.players.filter(p=>p.choice).length,
      mine:p.choice??null, answer:state==='settled'?'attack':null,
      players:r.players.map(x=>({id:x.id,name:x.name,choice:show?x.choice??null:null,points:state==='settled'?+(x.choice==='attack'):null}))};
  };
  function add(r,name){if(typeof name!=='string'||!name.trim()||name.trim().length>24)fail(400,'invalid_name');
    const p={id:randomBytes(8).toString('hex'),name:name.trim(),token:secret()};
    r.players.push(p);
    try { persist(rooms); } catch(e) { r.players.pop(); throw e; }
    return {token:p.token,room:snapshot(r,p)};
  }
  return {
    create(name) {
      for(const [key,x] of Object.entries(rooms))if(now()-x.createdAt>3600000)delete rooms[key];
      if(Object.keys(rooms).length>=limit)fail(503,'capacity');
      let code; do {code=randomBytes(5).toString('hex').toUpperCase()}while(rooms[code]);
      const r={code,createdAt:now(),players:[]};
      rooms[code]=r;
      try { return add(r,name); } catch(e) { delete rooms[code]; throw e; }
    },
    join(code,name){const r=rooms[code];if(!r)fail(404,'room_not_found');if(phase(r)!=='waiting')fail(409,'already_started');if(r.players.length>=10)fail(409,'room_full');return add(r,name);},
    get(code,token){const [r,p]=member(code,token);return snapshot(r,p);},
    start(code,token){const [r,p]=member(code,token);if(r.players[0]!==p)fail(403,'host_only');
      if(r.players.length<2)fail(409,'invite_first');
      if(!r.start){r.start=true;r.closeAt=now()+45000;r.resultAt=r.closeAt+12000;try { persist(rooms); }catch(e){delete r.start;delete r.closeAt;delete r.resultAt;throw e;}}return snapshot(r,p);},
    pick(code,token,choice){const [r,p]=member(code,token);
      if(!options.includes(choice))fail(400,'invalid_choice');
      if(p.choice===choice)return snapshot(r,p);
      if(p.choice)fail(409,'already_answered');
      if(phase(r)!=='open')fail(409,'closed');
      p.choice=choice;try {persist(rooms);}catch(e){delete p.choice;throw e;}return snapshot(r,p);}
  };
}
