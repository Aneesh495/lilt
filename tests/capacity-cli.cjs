/* Native v6 capacity scheduling and independent feasibility verification. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const [root, scratch] = process.argv.slice(2);
const program = path.join(scratch, "lilt.jarr");
const wrapper = path.join(root, "tools", "run-cli.sh");
const rooms = ["Alpha","Beta","Gamma"].map((id,i) => ({id,seats:12,equipment:[String(i)],blocked:[]}));
const job = (id,i,stop=1,units=1) => ({id,resources:[],pool_demands:[{pool_id:"kits",units}],
  meeting:{window:{start:0,stop},duration:1,preferred:0,attendees:4,equipment:[String(i)]}});
const requests = [job("A",0),job("B",1),job("C",2)];
const initial = {version:6,rooms,requests,pools:[{id:"kits",units:2}],pool_bookings:[],equipment_bookings:[],state_limit:1000};
let count=0;
function run(args, code) {
  const res=spawnSync("sh",[wrapper,program,...args],{cwd:scratch,encoding:"utf8",timeout:15000,killSignal:"SIGKILL"});
  if(res.error) throw res.error;
  assert.equal(res.status,code,res.stdout+res.stderr);
  count++;
  return res;
}
function plan(data,code) {
  fs.writeFileSync(path.join(scratch,"schedule.json"),JSON.stringify(data));
  const res=run(["plan-batch-capacity","--json","schedule.json"],code);
  assert.equal(code===2||code===4?res.stdout:res.stderr,"");
  const answer=JSON.parse(code===2||code===4?res.stderr:res.stdout);
  assert.equal(answer.version,6);
  return answer;
}
function verify(data,report,code) {
  fs.writeFileSync(path.join(scratch,"schedule.json"),JSON.stringify(data));
  fs.writeFileSync(path.join(scratch,"report.json"),JSON.stringify(report));
  return run(["verify-batch-capacity","schedule.json","report.json"],code);
}
function oracle(data,report) {
  const caps=new Map(data.pools.map(p=>[p.id,p.units]));
  const jobs=new Map(data.requests.map(p=>[p.id,p]));
  const booked=[...data.pool_bookings.map(p=>({pool_id:p.pool_id,units:p.units,start:p.blocked.start,stop:p.blocked.stop}))];
  for(const place of report.plan.placements) {
    assert.deepEqual(place.pool_demands,jobs.get(place.request_id).pool_demands);
    for(const claim of place.pool_demands) booked.push({...claim,start:place.start_minute,stop:place.stop_minute});
  }
  for(const [id,capacity] of caps) for(let minute=-1;minute<4;minute++) {
    const units=booked.filter(p=>p.pool_id===id&&p.start<=minute&&minute<p.stop).reduce((n,p)=>n+p.units,0);
    assert.ok(units<=capacity);
  }
}
const partial=plan(initial,3);
assert.equal(partial.status,"partial");
assert.deepEqual(partial.plan.unplaced,["C"]);
assert.equal(partial.plan.placements.length,2);
oracle(initial,partial);
assert.match(verify(initial,partial,0).stdout,/Feasible: 2 placed.*capacity verified/);
const flexible={...initial,requests:[job("A",0),job("B",1),job("C",2,2)]};
const complete=plan(flexible,0);
assert.equal(complete.plan.placements.length,3);
assert.equal(complete.plan.total_shift_minutes,1);
assert.equal(complete.plan.placements.find(x=>x.request_id==="C").start_minute,1);
oracle(flexible,complete);
assert.match(verify(flexible,complete,0).stdout,/Feasible: 3 placed.*capacity verified/);
assert.deepEqual(plan({...flexible,rooms:[...rooms].reverse(),requests:[...flexible.requests].reverse()},0),complete);
const adjacent={...initial,pool_bookings:[{id:"held",pool_id:"kits",blocked:{start:-1,stop:0},units:2}]};
const adjacentReport=plan(adjacent,3);oracle(adjacent,adjacentReport);
assert.equal(adjacentReport.plan.placements.length,2);
const overlap={...initial,pool_bookings:[{id:"held",pool_id:"kits",blocked:{start:0,stop:1},units:1}]};
const overlapReport=plan(overlap,3);oracle(overlap,overlapReport);
assert.equal(overlapReport.plan.placements.length,1);
for(const bad of [
  {...initial,pools:[...initial.pools,...initial.pools]},
  {...initial,requests:[{...requests[0],pool_demands:[{pool_id:"unknown",units:1}]}]},
  {...initial,requests:[job("A",0,1,1.5)]},
  {...initial,pool_bookings:[{id:"held",pool_id:"kits",blocked:{start:0,stop:1},units:3}]},
  {...initial,version:5},
]) assert.equal(plan(bad,2).status,"invalid");
const exhausted=plan({...initial,state_limit:1},4);
assert.equal(exhausted.status,"uncertified");
assert.ok(!("plan" in exhausted));
const over=structuredClone(partial);
over.status="complete";over.plan.unplaced=[];
over.plan.placements.push({request_id:"C",room_id:"Gamma",start_minute:0,stop_minute:1,resources:[],pool_demands:[{pool_id:"kits",units:1}]});
assert.match(verify(initial,over,2).stderr,/pool capacity exceeded/);
const wrong=structuredClone(partial);wrong.plan.placements[0].pool_demands[0].units=2;
assert.match(verify(initial,wrong,2).stderr,/pool_demands/);
const forged=structuredClone(partial);forged.plan.total_shift_minutes=17;
assert.match(verify(initial,forged,2).stderr,/reported shift/);
assert.match(verify({...initial,pools:[{id:"kits",units:1}]},partial,2).stderr,/pool capacity exceeded/);
console.log(`Lilt capacity batch CLI: ${count} scenarios verified.`);
