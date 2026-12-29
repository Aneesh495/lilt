/* Actual version-9 CLI; literal-minute independent verification of each world. */
const assert = require("node:assert/strict");
const fs = require("node:fs"), path = require("node:path"), crypto = require("node:crypto");
const {spawnSync} = require("node:child_process");
const [root,scratch] = process.argv.slice(2);
const program=path.join(scratch,"lilt.jarr"), wrapper=path.join(root,"tools","run-cli.sh");
let calls=0;
function write(name,value){fs.writeFileSync(path.join(scratch,name),JSON.stringify(value));}
function run(args,code){
  const r=spawnSync("sh",[wrapper,program,...args],{cwd:scratch,encoding:"utf8",timeout:15000,killSignal:"SIGKILL"});
  if(r.error)throw r.error;
  assert.equal(r.status,code,r.stdout+r.stderr);calls++;return r;
}
const job=(id,priority,start,stop,duration,preferred=start)=>({id,priority,previous:null,resources:[],
  pool_demands:[{pool_id:"kits",units:1}],meeting:{window:{start,stop},duration,preferred,attendees:4,equipment:[]}});
const closure=(start,stop)=>({room_id:"Alpha",blocked:{start,stop}});
const scene=(id,room_closures=[],pool_holds=[])=>({id,room_closures,pool_holds,equipment_holds:[]});
const hold=(id,start,stop)=>({id,pool_id:"kits",blocked:{start,stop},units:1});
const schedule=(requests,scenarios)=>({version:9,rooms:[{id:"Alpha",seats:20,equipment:[],blocked:[]}],
  requests,pools:[{id:"kits",units:1}],pool_bookings:[],equipment_bookings:[],state_limit:1000,scenarios});
function plan(data,code=0){
  write("input.json",data);
  const r=run(["plan-batch-recourse","--json","input.json"],code);
  assert.equal(code===0?r.stderr:r.stdout,"");
  const report=JSON.parse(code===0?r.stdout:r.stderr);
  assert.equal(report.version,9);
  if(code!==2)assert.equal(report.source_sha256,crypto.createHash("sha256").update(JSON.stringify(data)).digest("hex"));
  return report;
}
function verify(data,report,code=0){
  write("input.json",data);write("receipt.json",report);
  return run(["verify-batch-recourse","input.json","receipt.json"],code);
}
const score=(data,receipt,scenarios,prior=[])=>{
  const placements=receipt.plan.placements;
  const byId=new Map(placements.map(p=>[p.request_id,p]));
  const old=new Map(prior.map(p=>[p.request_id,p]));
  const s={tier3:0,tier2:0,tier1:0,tier0:0,changed_prior:0,total_shift:0};
  assert.equal(byId.size,placements.length);
  for(const j of data.requests){
    const p=byId.get(j.id), before=old.get(j.id);
    if(before&&(!p||p.room_id!==before.room_id||p.start_minute!==before.start_minute))s.changed_prior++;
    if(!p){assert.ok(receipt.plan.unplaced.includes(j.id));continue;}
    assert.equal(p.room_id,"Alpha");assert.equal(p.stop_minute-p.start_minute,j.meeting.duration);
    assert.ok(p.start_minute>=j.meeting.window.start&&p.stop_minute<=j.meeting.window.stop);
    s["tier"+j.priority]++;s.total_shift+=Math.abs(p.start_minute-j.meeting.preferred);
    assert.deepEqual(p.pool_demands,j.pool_demands);
    for(const sc of scenarios){
      for(let t=p.start_minute;t<p.stop_minute;t++){
        assert.ok(!sc.room_closures.some(c=>c.blocked.start<=t&&t<c.blocked.stop));
        const load=placements.filter(q=>q.start_minute<=t&&t<q.stop_minute).length+
          sc.pool_holds.filter(h=>h.blocked.start<=t&&t<h.blocked.stop).reduce((a,h)=>a+h.units,0);
        assert.ok(load<=1);
      }
    }
  }
  assert.equal(byId.size+receipt.plan.unplaced.length,data.requests.length);
  assert.deepEqual(receipt.objective,s);
  assert.equal(receipt.plan.total_shift_minutes,s.total_shift);
};
function churn(before,after){
  const old=new Map(before.map(p=>[p.request_id,p])), next=new Map(after.map(p=>[p.request_id,p]));
  return {moved:[...old].filter(([id,p])=>next.has(id)&&(next.get(id).room_id!==p.room_id||next.get(id).start_minute!==p.start_minute)).length,
    removed:[...old].filter(([id])=>!next.has(id)).length,added:[...next].filter(([id])=>!old.has(id)).length};
}
const split=schedule([job("A",3,0,2,1)],[scene("west",[closure(1,2)]),scene("east",[closure(0,1)])]);
const report=plan(split);
assert.equal(report.status,"certified");assert.equal(report.common.status,"partial");
assert.deepEqual(report.common.plan.unplaced,["A"]);assert.deepEqual(report.worlds.map(w=>w.id),["east","west"]);
assert.equal(report.max_churn,1);assert.equal(report.worst.tier3,1);
score(split,report.common,split.scenarios);
for(const w of report.worlds){
  score(split,w.result,split.scenarios.filter(s=>s.id===w.id),report.common.plan.placements);
  assert.deepEqual(w.churn,{moved:0,removed:0,added:1});assert.equal(w.result.status,"complete");
}
assert.equal(report.total_visited,report.common.effort.visited+report.worlds.reduce((n,w)=>n+w.result.effort.visited,0));
assert.match(verify(split,report).stdout,/not an optimality proof/);
const reordered={...split,scenarios:[...split.scenarios].reverse()};
const r2=plan(reordered);
assert.deepEqual({...r2,source_sha256:null},{...report,source_sha256:null});
assert.equal(verify(reordered,report,2).status,2);
const alternate={...split,scenarios:[scene("west",[],[hold("closed",1,2)]),scene("east",[closure(0,1)])]};
assert.equal(verify(alternate,report,2).status,2);
const change=(f)=>{const q=structuredClone(report);f(q);verify(split,q,2);};
change(q=>q.worlds.reverse());
change(q=>q.worlds[1].id=q.worlds[0].id);
change(q=>q.worlds.pop());
change(q=>q.common.objective.tier3++);
change(q=>q.worlds[0].result.plan.placements[0].start_minute=0);
change(q=>q.worlds[0].result.objective.changed_prior++);
change(q=>q.worlds[0].churn.added++);
change(q=>q.worst.total_shift++);
change(q=>q.max_churn++);
change(q=>q.total_visited++);
change(q=>q.worlds[0].result.effort.visited=1001);
change(q=>q.common.effort.pruned=q.common.effort.visited+1);
change(q=>q.version=8);
change(q=>q.common.objective.extra=0);
change(q=>q.worlds[0].result.status="partial");
const exhausted=plan({...split,state_limit:1},4);
assert.equal(exhausted.status,"uncertified");assert.ok(!("worlds" in exhausted)&&!("common" in exhausted));
verify({...split,state_limit:1},exhausted,2);
plan({...split,version:8},2);
plan({...split,scenarios:[scene("same"),scene("same")]},2);
const stable=schedule([job("A",3,0,4,1),job("B",1,0,4,1,3)],
  [scene("a",[],[hold("busy",1,2)]),scene("b",[closure(2,3)])]);
const sr=plan(stable);
score(stable,sr.common,stable.scenarios);
for(const w of sr.worlds){
  score(stable,w.result,stable.scenarios.filter(s=>s.id===w.id),sr.common.plan.placements);
  assert.deepEqual(w.churn,churn(sr.common.plan.placements,w.result.plan.placements));
}
verify(stable,sr);

// Exact v10 joint objective on the concrete tied-baseline native fixture.
// The v9 fixture and original verifier are intentionally left unchanged.
const jointJob=(id,priority,start,stop,preferred,equipment=[])=>({
  id,priority,previous:null,resources:[],pool_demands:[],
  meeting:{window:{start,stop},duration:1,preferred,attendees:1,equipment}
});
const jointRoom=(id,equipment)=>({id,seats:20,equipment,blocked:[]});
const jointInput={version:10,rooms:[jointRoom("Alpha",["A-only"]),jointRoom("Beta",["B-only"])],
  requests:[jointJob("J0",1,2,3,2,["B-only"]),jointJob("J1",0,0,2,1,["A-only"]),
    jointJob("J2",1,1,3,1),jointJob("J3",0,1,2,1,["A-only"])],
  pools:[],pool_bookings:[],equipment_bookings:[],state_limit:10000,
  scenarios:[scene("base-a"),scene("closed",[
    {room_id:"Alpha",blocked:{start:0,stop:1}},{room_id:"Beta",blocked:{start:0,stop:1}}]),scene("base-b")]};
function jointPlan(data,code=0){
  write("joint.json",data);
  const out=run(["plan-batch-joint-recourse","--json","joint.json"],code);
  assert.equal(code===0?out.stderr:out.stdout,"");
  const value=JSON.parse(code===0?out.stdout:out.stderr);
  assert.equal(value.version,10);
  if(code!==2)assert.equal(value.source_sha256,crypto.createHash("sha256").update(JSON.stringify(data)).digest("hex"));
  return value;
}
function jointVerify(data,value,code=0){
  write("joint.json",data);write("joint-receipt.json",value);
  return run(["verify-batch-joint-recourse","joint.json","joint-receipt.json"],code);
}
function jointScore(data,record,worlds,prior=[]){
  const plan=record.plan, byId=new Map(plan.placements.map(p=>[p.request_id,p]));
  const old=new Map(prior.map(p=>[p.request_id,p]));
  const obj={tier3:0,tier2:0,tier1:0,tier0:0,changed_prior:0,total_shift:0};
  assert.equal(byId.size,plan.placements.length);
  assert.equal(new Set(plan.unplaced).size,plan.unplaced.length);
  assert.equal(byId.size+plan.unplaced.length,data.requests.length);
  for(const j of data.requests){
    const p=byId.get(j.id),before=old.get(j.id);
    if(before&&(!p||p.room_id!==before.room_id||p.start_minute!==before.start_minute))obj.changed_prior++;
    if(!p){assert.ok(plan.unplaced.includes(j.id));continue;}
    assert.ok(!plan.unplaced.includes(j.id));
    const room=data.rooms.find(r=>r.id===p.room_id);
    assert.ok(room&&j.meeting.equipment.every(e=>room.equipment.includes(e)));
    assert.equal(p.stop_minute-p.start_minute,j.meeting.duration);
    assert.ok(p.start_minute>=j.meeting.window.start&&p.stop_minute<=j.meeting.window.stop);
    assert.equal(p.resources.length,0);assert.equal(p.pool_demands.length,0);
    for(const w of worlds){
      for(let t=p.start_minute;t<p.stop_minute;t++){
        assert.ok(!w.room_closures.some(c=>c.room_id===p.room_id&&c.blocked.start<=t&&t<c.blocked.stop));
        assert.equal(plan.placements.filter(q=>q.room_id===p.room_id&&q.start_minute<=t&&t<q.stop_minute).length,1);
      }
    }
    obj["tier"+j.priority]++;obj.total_shift+=Math.abs(p.start_minute-j.meeting.preferred);
  }
  assert.deepEqual(record.objective,obj);
  assert.equal(plan.total_shift_minutes,obj.total_shift);
}
const joint=jointPlan(jointInput);
assert.equal(joint.status,"certified");assert.equal(joint.evaluated.length,2);
assert.equal(joint.max_churn,1);
assert.deepEqual(joint.common.plan.unplaced,["J1"]);
assert.deepEqual(joint.worlds.map(w=>w.id),["base-a","base-b","closed"]);
jointScore(jointInput,joint.common,jointInput.scenarios);
for(const entry of joint.evaluated)jointScore(jointInput,{plan:entry.plan,objective:joint.common.objective},jointInput.scenarios);
for(const w of joint.worlds){
  jointScore(jointInput,w.result,jointInput.scenarios.filter(s=>s.id===w.id),joint.common.plan.placements);
  assert.deepEqual(w.churn,churn(joint.common.plan.placements,w.result.plan.placements));
}
assert.equal(joint.total_visited,joint.common.effort.visited+joint.evaluated.reduce((sum,x)=>sum+x.visited,0));
assert.match(jointVerify(jointInput,joint).stdout,/exact canonical campaign replay matched/);
const jointReverse={...jointInput,scenarios:[...jointInput.scenarios].reverse(),requests:[...jointInput.requests].reverse()};
const jointReordered=jointPlan(jointReverse);
assert.deepEqual({...jointReordered,source_sha256:null},{...joint,source_sha256:null});
jointVerify(jointReverse,joint,2);
const altered=(f)=>{const x=structuredClone(joint);f(x);jointVerify(jointInput,x,2);};
altered(q=>q.evaluated.reverse());
altered(q=>q.evaluated.pop());
altered(q=>q.evaluated[0].visited++);
altered(q=>q.evaluated[0].worst.tier3++);
altered(q=>q.evaluated[0].max_churn++);
altered(q=>q.common.objective.tier3++);
altered(q=>q.worlds[0].churn.moved++);
altered(q=>q.worlds[0].result.plan.placements[0].start_minute++);
altered(q=>q.total_visited++);
altered(q=>q.source_sha256="0".repeat(64));
altered(q=>q.version=9);
altered(q=>q.extra="forged");
const exact=jointPlan({...jointInput,state_limit:joint.total_visited});
assert.deepEqual({...exact,source_sha256:null},{...joint,source_sha256:null});
const short=jointPlan({...jointInput,state_limit:joint.total_visited-1},4);
assert.equal(short.status,"uncertified");assert.ok(!("common" in short)&&!("evaluated" in short)&&!("worlds" in short));
jointVerify({...jointInput,state_limit:joint.total_visited-1},short,2);
jointPlan({...jointInput,version:9},2);
console.log("Joint v10: exact selected and cohort replay, independent placements and tamper controls passed.");

console.log("Recourse CLI: "+calls+" real command controls passed.");
