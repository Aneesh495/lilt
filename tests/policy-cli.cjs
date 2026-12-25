/* Actual native priority/stability wire and independent reported-score controls. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {spawnSync} = require("node:child_process");
const [root, scratch] = process.argv.slice(2);
const program = path.join(scratch,"lilt.jarr");
const wrapper = path.join(root,"tools","run-cli.sh");
const rooms=[{id:"Alpha",seats:20,equipment:[],blocked:[]}];
const prior=(id,start,stop)=>({request_id:id,room_id:"Alpha",start,stop});
const job=(id,tier,start,stop,duration,preferred=start,previous=null)=>({
  id,priority:tier,previous,resources:[],pool_demands:[{pool_id:"kits",units:1}],
  meeting:{window:{start,stop},duration,preferred,attendees:4,equipment:[]}});
const scenario=requests=>({version:7,rooms,requests,pools:[{id:"kits",units:1}],
  pool_bookings:[],equipment_bookings:[],state_limit:1000});
let count=0;
function run(args,code) {
  const r=spawnSync("sh",[wrapper,program,...args],{cwd:scratch,encoding:"utf8",timeout:15000,killSignal:"SIGKILL"});
  if(r.error) throw r.error;
  assert.equal(r.status,code,r.stdout+r.stderr);
  count++; return r;
}
function write(name, data) { fs.writeFileSync(path.join(scratch,name),JSON.stringify(data)); }
function plan(data,code) {
  write("policy.json",data);
  const r=run(["plan-batch-policy","--json","policy.json"],code);
  assert.equal(code===2||code===4?r.stdout:r.stderr,"");
  const result=JSON.parse(code===2||code===4?r.stderr:r.stdout);
  assert.equal(result.version,7); return result;
}
function verify(data,report,code) {
  write("policy.json",data); write("report.json",report);
  return run(["verify-batch-policy","policy.json","report.json"],code);
}
function oracle(data,report) {
  const byId=new Map(report.plan.placements.map(p=>[p.request_id,p]));
  const objective={tier3:0,tier2:0,tier1:0,tier0:0,changed_prior:0,total_shift:0};
  for(const req of data.requests) {
    const p=byId.get(req.id), old=req.previous;
    if(p) {
      objective["tier"+req.priority]++;
      objective.total_shift+=Math.abs(p.start_minute-req.meeting.preferred);
      assert.deepEqual(p.pool_demands,req.pool_demands);
      assert.equal(p.stop_minute-p.start_minute,req.meeting.duration);
      assert.ok(p.start_minute>=req.meeting.window.start&&p.stop_minute<=req.meeting.window.stop);
    }
    if(old&&(!p||p.room_id!==old.room_id||p.start_minute!==old.start||p.stop_minute!==old.stop)) objective.changed_prior++;
  }
  assert.deepEqual(report.objective,objective);
  assert.equal(report.plan.total_shift_minutes,objective.total_shift);
}
const competition=scenario([job("High",3,0,2,2),job("A",0,0,1,1,0,prior("A",0,1)),job("B",0,1,2,1)]);
const result=plan(competition,3);
assert.deepEqual(result.plan.placements.map(p=>p.request_id),["High"]);
assert.deepEqual(result.objective,{tier3:1,tier2:0,tier1:0,tier0:0,changed_prior:1,total_shift:0});
oracle(competition,result);
assert.match(verify(competition,result,0).stdout,/policy score verified \(not an optimality proof\)/);
const stable=scenario([job("A",1,0,2,1,0,prior("A",1,2))]);
const retained=plan(stable,0);
assert.equal(retained.plan.placements[0].start_minute,1);
assert.equal(retained.objective.changed_prior,0);
assert.equal(retained.objective.total_shift,1);
oracle(stable,retained);
assert.match(verify(stable,retained,0).stdout,/Feasible: 1 placed/);
const touching=scenario([job("A",1,0,1,1),job("B",2,1,2,1)]);
const both=plan(touching,0); oracle(touching,both);
assert.equal(both.plan.placements.length,2);
assert.equal(verify(touching,both,0).status,0);
const over=structuredClone(both);
over.plan.placements[1].start_minute=0;over.plan.placements[1].stop_minute=1;
assert.equal(verify(touching,over,2).status,2);
const changed=structuredClone(result);changed.objective.changed_prior=0;
assert.match(verify(competition,changed,2).stderr,/policy score/);
const wrong=structuredClone(result);wrong.plan.placements[0].pool_demands[0].units=2;
assert.match(verify(competition,wrong,2).stderr,/pool_demands/);
const wrongStatus=structuredClone(result);wrongStatus.status="complete";
assert.match(verify(competition,wrongStatus,2).stderr,/status/);
assert.match(verify(competition,{...result,version:6},2).stderr,/unsupported policy report/);
// A feasible nonoptimal plan with an accurately recomputed objective is
// valid evidence. The replay verifier must not pretend to prove optimality.
const feasibleLower=structuredClone(result);
feasibleLower.plan.placements=[{request_id:"A",room_id:"Alpha",start_minute:0,stop_minute:1,resources:[],pool_demands:[{pool_id:"kits",units:1}]},
  {request_id:"B",room_id:"Alpha",start_minute:1,stop_minute:2,resources:[],pool_demands:[{pool_id:"kits",units:1}]}];
feasibleLower.plan.unplaced=["High"];
feasibleLower.objective={tier3:0,tier2:0,tier1:0,tier0:2,changed_prior:0,total_shift:0};
oracle(competition,feasibleLower);
assert.match(verify(competition,feasibleLower,0).stdout,/not an optimality proof/);
const exhausted=plan({...competition,state_limit:1},4);
assert.equal(exhausted.status,"uncertified");
assert.ok(!("plan" in exhausted)&&!("objective" in exhausted));
assert.equal(verify(competition,exhausted,2).status,2);
const base=job("X",2,0,2,1);
const missingPriority={...base}; delete missingPriority.priority;
const missingPrevious={...base}; delete missingPrevious.previous;
for(const bad of [
  {...competition,version:6}, scenario([missingPriority]), scenario([missingPrevious]),
  scenario([{...base,priority:4}]), scenario([{...base,priority:1.5}]),
  scenario([{...base,priority:"2"}]), scenario([{...base,previous:prior("Y",0,1)}]),
  scenario([{...base,previous:prior("X",1,1)}]), scenario([base,base])
]) assert.equal(plan(bad,2).status,"invalid");
console.log(`Lilt policy batch CLI: ${count} scenarios verified.`);
