/* Native v8 CLI: independent common-plan and exact captured-text replay controls. */
const assert=require("node:assert/strict");
const fs=require("node:fs"), path=require("node:path"), crypto=require("node:crypto");
const {spawnSync}=require("node:child_process");
const [root,scratch]=process.argv.slice(2);
const program=path.join(scratch,"lilt.jarr"), wrapper=path.join(root,"tools","run-cli.sh");
let calls=0;
const write=(name,value)=>fs.writeFileSync(path.join(scratch,name),JSON.stringify(value));
const digest=value=>crypto.createHash("sha256").update(JSON.stringify(value),"utf8").digest("hex");
function run(args,expected) {
  const r=spawnSync("sh",[wrapper,program,...args],{cwd:scratch,encoding:"utf8",timeout:15000,killSignal:"SIGKILL"});
  if(r.error) throw r.error;
  assert.equal(r.status,expected,r.stdout+r.stderr);
  calls++; return r;
}
function plan(data,code) {
  write("robust.json",data);
  const r=run(["plan-batch-robust","--json","robust.json"],code);
  assert.equal(code===2||code===4?r.stdout:r.stderr,"");
  const report=JSON.parse(code===2||code===4?r.stderr:r.stdout);
  assert.equal(report.version,8);
  if(code!==2) assert.equal(report.source_sha256,digest(data));
  return report;
}
function verify(data,report,code) {
  write("robust.json",data);write("robust-report.json",report);
  return run(["verify-batch-robust","robust.json","robust-report.json"],code);
}
const job=(id,priority,start,stop,duration,preferred=start)=>({id,priority,previous:null,
  resources:[],pool_demands:[{pool_id:"kits",units:1}],
  meeting:{window:{start,stop},duration,preferred,attendees:4,equipment:[]}});
const scene=(id,room_closures=[],pool_holds=[],equipment_holds=[])=>({id,room_closures,equipment_holds,pool_holds});
const closure=(start,stop,room_id="Alpha")=>({room_id,blocked:{start,stop}});
const hold=(id,start,stop)=>({id,pool_id:"kits",blocked:{start,stop},units:1});
const schedule=(requests,scenarios)=>({version:8,rooms:[{id:"Alpha",seats:20,equipment:[],blocked:[]}],
  requests,pools:[{id:"kits",units:1}],pool_bookings:[],equipment_bookings:[],state_limit:1000,scenarios});
const overlap=(a,b)=>a.start<b.stop&&b.start<a.stop;
function independent(data,report) {
  const byId=new Map(report.plan.placements.map(p=>[p.request_id,p]));
  const objective={tier3:0,tier2:0,tier1:0,tier0:0,changed_prior:0,total_shift:0};
  assert.equal(byId.size,report.plan.placements.length);
  for(const req of data.requests) {
    const p=byId.get(req.id);
    if(!p) {assert.ok(report.plan.unplaced.includes(req.id));continue;}
    assert.equal(p.room_id,"Alpha");assert.equal(p.stop_minute-p.start_minute,req.meeting.duration);
    assert.ok(p.start_minute>=req.meeting.window.start&&p.stop_minute<=req.meeting.window.stop);
    objective["tier"+req.priority]++;objective.total_shift+=Math.abs(p.start_minute-req.meeting.preferred);
    assert.deepEqual(p.pool_demands,req.pool_demands);
    for(const sc of data.scenarios) {
      const slot={start:p.start_minute,stop:p.stop_minute};
      assert.ok(!sc.room_closures.some(c=>c.room_id===p.room_id&&overlap(c.blocked,slot)));
      for(let minute=slot.start;minute<slot.stop;minute++) {
        const load=report.plan.placements.filter(q=>q.start_minute<=minute&&minute<q.stop_minute).length+
          sc.pool_holds.filter(h=>h.blocked.start<=minute&&minute<h.blocked.stop).reduce((a,h)=>a+h.units,0);
        assert.ok(load<=1);
      }
    }
  }
  assert.deepEqual(report.objective,objective);
  assert.equal(report.plan.total_shift_minutes,objective.total_shift);
}
const split=schedule([job("A",3,0,2,1)],[scene("east",[closure(0,1)]),scene("west",[closure(1,2)])]);
const none=plan(split,3);
assert.equal(none.status,"partial");assert.deepEqual(none.plan.unplaced,["A"]);
assert.deepEqual(none.scenario_ids,["east","west"]);assert.equal(none.scenario_count,2);
assert.equal(plan({...split,scenarios:[split.scenarios[0]]},0).status,"complete");
assert.equal(plan({...split,scenarios:[split.scenarios[1]]},0).status,"complete");
independent(split,none);assert.match(verify(split,none,0).stdout,/robust score verified in 2 scenarios/);

const stable=schedule([job("A",2,0,4,1),job("B",1,0,4,1)],
  [scene("z",[],[hold("early",0,1)]),scene("a",[],[hold("late",3,4)])]);
const both=plan(stable,0);independent(stable,both);
assert.deepEqual(both.plan.placements.map(p=>p.start_minute).sort((a,b)=>a-b),[1,2]);
assert.deepEqual(both.scenario_ids,["a","z"]);
assert.match(verify(stable,both,0).stdout,/not an optimality proof/);
const shuffled={...stable,scenarios:stable.scenarios.slice().reverse()};
const other=plan(shuffled,0);assert.deepEqual(other.objective,both.objective);assert.deepEqual(other.plan,both.plan);
assert.notEqual(other.source_sha256,both.source_sha256);
assert.match(verify(shuffled,both,2).stderr,/source digest mismatch/);
assert.match(verify(stable,{...both,scenario_ids:["a","a"]},2).stderr,/scenario IDs mismatch/);
assert.match(verify(stable,{...both,scenario_count:3},2).stderr,/scenario count mismatch/);
assert.match(verify(stable,{...both,source_sha256:"0".repeat(64)},2).stderr,/digest mismatch/);
assert.match(verify(stable,{...both,effort:{visited:1001,pruned:0}},2).stderr,/state limit/);
assert.match(verify(stable,{...both,objective:{...both.objective,tier3:1}},2).stderr,/score|objective/);
const infeasible=structuredClone(both);
infeasible.plan.placements[0].start_minute=0;infeasible.plan.placements[0].stop_minute=1;
assert.equal(verify(stable,infeasible,2).status,2);
assert.match(verify(stable,{...both,version:7},2).stderr,/unsupported robust report/);
const exhausted=plan({...stable,state_limit:1},4);
assert.equal(exhausted.status,"uncertified");assert.ok(!("plan" in exhausted)&&!("objective" in exhausted));
assert.equal(verify({...stable,state_limit:1},exhausted,2).status,2);
for(const invalid of [
  {...stable,version:7},{...stable,extra:true},{...stable,scenarios:[]},
  {...stable,scenarios:Array.from({length:9},(_,i)=>scene(String(i)))},
  {...stable,scenarios:[scene("same"),scene("same")]},
  {...stable,scenarios:[scene("  ")]},
  {...stable,scenarios:[scene("bad",[closure(0,1,"Absent")])]},
  {...stable,scenarios:[scene("bad",[closure(1,0)])]},
  {...stable,scenarios:[{...scene("bad"),unexpected:1}]},
  {...stable,scenarios:[scene("bad",[],[hold("reversed",2,1)])]}
]) assert.equal(plan(invalid,2).status,"invalid");
console.log(`Lilt robust batch CLI: ${calls} scenarios verified.`);
