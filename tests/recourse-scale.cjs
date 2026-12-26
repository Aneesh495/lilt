/* Representative eight-request native campaign with an independent finite
 * component oracle. This fixture's four time windows are disjoint; no global
 * independence assumption is made for arbitrary user input. */
const assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path");
const {spawnSync}=require("node:child_process"),crypto=require("node:crypto");
const [root,scratch]=process.argv.slice(2);
const program=path.join(scratch,"lilt.jarr"),wrap=path.join(root,"tools","run-cli.sh");
const raw=fs.readFileSync(path.join(root,"examples","recourse-campaign.json"),"utf8");
const dataset=JSON.parse(raw);
const input=path.join(scratch,"scale.json"),receipt=path.join(scratch,"scale-report.json");
function run(args,code=0){
  const r=spawnSync("sh",[wrap,program,...args],{cwd:scratch,encoding:"utf8",timeout:30000,killSignal:"SIGKILL"});
  if(r.error)throw r.error;
  assert.equal(r.status,code,r.stdout+r.stderr);return r;
}
const overlap=(a,b)=>a.start<b.stop&&b.start<a.stop;
const has=(list,id)=>list.includes(id);
const scoreKeys=["tier3","tier2","tier1","tier0","changed_prior","total_shift"];
const empty=()=>Object.fromEntries(scoreKeys.map(k=>[k,0]));
const tuple=s=>[s.tier3,s.tier2,s.tier1,s.tier0,-s.changed_prior,-s.total_shift];
const better=(a,b)=>{
  const x=tuple(a),y=tuple(b);
  for(let i=0;i<x.length;i++)if(x[i]!==y[i])return x[i]>y[i];
  return false;
};
const same=(a,b)=>a&&b&&a.room_id===b.room_id&&a.start===b.start&&a.stop===b.stop;
const group=job=>Math.floor((job.meeting.window.start-60)/10);
function alternatives(job,data){
  const m=job.meeting;
  const out=[null];
  for(const room of data.rooms){
    if(room.seats<m.attendees||!m.equipment.every(e=>has(room.equipment,e)))continue;
    for(let start=m.window.start;start+m.duration<=m.window.stop;start++){
      const p={id:job.id,room_id:room.id,start,stop:start+m.duration,job};
      if(!room.blocked.some(b=>overlap(p,b)))out.push(p);
    }
  }
  return out;
}
function feasible(slots,data,scene){
  for(const p of slots){
    if(scene.room_closures.some(h=>h.room_id===p.room_id&&overlap(p,h.blocked)))return false;
    if([...data.equipment_bookings,...scene.equipment_holds].some(h=>has(p.job.resources,h.resource_id)&&overlap(p,h.blocked)))return false;
    for(const q of slots){
      if(p===q||!overlap(p,q))continue;
      if(p.room_id===q.room_id||p.job.resources.some(r=>has(q.job.resources,r)))return false;
    }
    for(let t=p.start;t<p.stop;t++)for(const pool of data.pools){
      const load=slots.filter(q=>q.start<=t&&t<q.stop).reduce((n,q)=>n+q.job.pool_demands.filter(d=>d.pool_id===pool.id).reduce((x,d)=>x+d.units,0),0)
        + [...data.pool_bookings,...scene.pool_holds].filter(h=>h.pool_id===pool.id&&h.blocked.start<=t&&t<h.blocked.stop).reduce((n,h)=>n+h.units,0);
      if(load>pool.units)return false;
    }
  }
  return true;
}
function objective(jobs,slots,prior){
  const by=new Map(slots.map(p=>[p.id,p]));
  const s=empty();
  for(const job of jobs){
    const p=by.get(job.id),old=prior.get(job.id);
    if(old&&!same(p,old))s.changed_prior++;
    if(p){s["tier"+job.priority]++;s.total_shift+=Math.abs(p.start-job.meeting.preferred);}
  }
  return s;
}
function oracle(data,scenes,prior){
  const total=empty();
  for(let b=0;b<4;b++){
    const jobs=data.requests.filter(j=>group(j)===b);
    assert.equal(jobs.length,2); // exact fixture separability, not assumed in native engine
    const opts=jobs.map(j=>alternatives(j,data));let best=null;
    for(const a of opts[0])for(const b of opts[1]){
      const slots=[a,b].filter(Boolean);
      if(!scenes.every(sc=>feasible(slots,data,sc)))continue;
      const s=objective(jobs,slots,prior);
      if(!best||better(s,best))best=s;
    }
    assert.ok(best);
    for(const k of scoreKeys)total[k]+=best[k];
  }
  return total;
}
function readPlan(report,data,scenes,prior){
  const jobs=new Map(data.requests.map(j=>[j.id,j]));
  const slots=report.plan.placements.map(p=>({id:p.request_id,room_id:p.room_id,start:p.start_minute,stop:p.stop_minute,job:jobs.get(p.request_id)}));
  const ids=[...slots.map(p=>p.id),...report.plan.unplaced];
  assert.deepEqual([...ids].sort(),[...jobs.keys()].sort());
  for(const p of slots){
    assert.ok(alternatives(p.job,data).some(q=>same(p,q)));
    const raw=report.plan.placements.find(x=>x.request_id===p.id);
    assert.deepEqual(raw.resources,p.job.resources);
    assert.deepEqual(raw.pool_demands,p.job.pool_demands);
  }
  assert.ok(scenes.every(sc=>feasible(slots,data,sc)));
  assert.deepEqual(report.objective,objective(data.requests,slots,prior));
  assert.deepEqual(report.objective,oracle(data,scenes,prior));
  return slots;
}
function churn(before,after){
  const old=new Map(before.map(p=>[p.id,p])),now=new Map(after.map(p=>[p.id,p]));
  return {moved:[...old].filter(([id,p])=>now.has(id)&&!same(now.get(id),p)).length,
    removed:[...old].filter(([id])=>!now.has(id)).length,added:[...now].filter(([id])=>!old.has(id)).length};
}
fs.writeFileSync(input,raw);
let first=run(["plan-batch-recourse","--json",input]).stdout;
let second=run(["plan-batch-recourse","--json",input]).stdout;
assert.equal(first,second);
let report=JSON.parse(first);
assert.equal(report.status,"certified");
assert.equal(report.source_sha256,crypto.createHash("sha256").update(raw).digest("hex"));
const common=readPlan(report.common,dataset,dataset.scenarios,new Map());
const prior=new Map(common.map(p=>[p.id,p]));
assert.ok(report.common.plan.unplaced.length>0);
assert.deepEqual(report.worlds.map(w=>w.id),dataset.scenarios.map(sc=>sc.id).sort());
let worst=null,max=0,used=report.common.effort.visited,hasGain=false;
for(const w of report.worlds){
  const sc=dataset.scenarios.find(s=>s.id===w.id);
  const slots=readPlan(w.result,dataset,[sc],prior);
  const ch=churn(common,slots);assert.deepEqual(w.churn,ch);
  assert.ok(w.result.effort.visited>=1&&w.result.effort.pruned<=w.result.effort.visited);
  if(slots.length>common.length)hasGain=true;
  max=Math.max(max,ch.moved+ch.removed+ch.added);used+=w.result.effort.visited;
  if(!worst||better(worst,w.result.objective))worst=w.result.objective;
}
assert.ok(hasGain);assert.deepEqual(report.worst,worst);assert.equal(report.max_churn,max);
assert.equal(report.total_visited,used);assert.ok(used<=dataset.state_limit);
fs.writeFileSync(receipt,first);
assert.match(run(["verify-batch-recourse",input,receipt]).stdout,/verified in 5 scenarios/);
// Exact shared effort boundary: a one-short budget must not leak a partial certified campaign.
const short={...dataset,state_limit:used-1};fs.writeFileSync(input,JSON.stringify(short));
const failure=JSON.parse(run(["plan-batch-recourse","--json",input],4).stderr);
assert.equal(failure.status,"uncertified");assert.ok(!("common" in failure)&&!("worlds" in failure));
const exact={...dataset,state_limit:used};fs.writeFileSync(input,JSON.stringify(exact));
const exactReport=JSON.parse(run(["plan-batch-recourse","--json",input]).stdout);
assert.equal(exactReport.total_visited,used);
console.log("Recourse scale: 8 requests, 5 scenarios, "+common.length+" common placements, "+used+
  " states; independent component-score and replay checks, exact shared-budget boundary passed.");
