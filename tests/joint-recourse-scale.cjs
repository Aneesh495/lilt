/* Version-10 end-to-end witness against a completely enumerated finite campaign.
 * The oracle enumerates every literal placement vector; it shares no search,
 * pruning, or score implementation with the native Pyret solver. */
const assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path");
const {spawnSync}=require("node:child_process"),crypto=require("node:crypto");
const [root,scratch]=process.argv.slice(2);
const raw=fs.readFileSync(path.join(root,"examples","joint-recourse-campaign.json"),"utf8");
const data=JSON.parse(raw),jobs=data.requests,program=path.join(scratch,"lilt.jarr");
const wrap=path.join(root,"tools","run-cli.sh");
const input=path.join(scratch,"joint-scale.json"),receipt=path.join(scratch,"joint-scale-report.json");
function run(args,code=0){
  const r=spawnSync("sh",[wrap,program,...args],{cwd:scratch,encoding:"utf8",timeout:30000,killSignal:"SIGKILL"});
  if(r.error)throw r.error;
  assert.equal(r.status,code,r.stdout+r.stderr);return r;
}
const spans=(a,b)=>a.start<b.stop&&b.start<a.stop;
const keys=["tier3","tier2","tier1","tier0","changed_prior","total_shift"];
const empty=()=>Object.fromEntries(keys.map(k=>[k,0]));
const compare=(a,b)=>{
  for(const k of keys)if(a[k]!==b[k])return k.startsWith("tier")?a[k]-b[k]:b[k]-a[k];
  return 0;
};
const key=p=>JSON.stringify(p);
const same=(a,b)=>key(a)===key(b);
function options(job){
  const m=job.meeting,out=[null];
  for(const r of data.rooms){
    if(r.seats<m.attendees||!m.equipment.every(x=>r.equipment.includes(x)))continue;
    for(let start=m.window.start;start+m.duration<=m.window.stop;start++){
      const p={room_id:r.id,start,stop:start+m.duration};
      if(!r.blocked.some(b=>spans(p,b)))out.push(p);
    }
  }
  return out;
}
function feasible(plan,world){
  for(let i=0;i<jobs.length;i++){
    const p=plan[i],j=jobs[i];if(!p)continue;
    if(world.room_closures.some(h=>h.room_id===p.room_id&&spans(p,h.blocked)))return false;
    if([...data.equipment_bookings,...world.equipment_holds].some(h=>j.resources.includes(h.resource_id)&&spans(p,h.blocked)))return false;
    for(let k=i+1;k<jobs.length;k++){
      const q=plan[k];if(!q||!spans(p,q))continue;
      if(p.room_id===q.room_id||j.resources.some(r=>jobs[k].resources.includes(r)))return false;
    }
    for(let t=p.start;t<p.stop;t++)for(const pool of data.pools){
      const count=plan.reduce((n,q,k)=>n+(q&&q.start<=t&&t<q.stop?
        jobs[k].pool_demands.filter(x=>x.pool_id===pool.id).reduce((m,x)=>m+x.units,0):0),0);
      const held=[...data.pool_bookings,...world.pool_holds].filter(h=>h.pool_id===pool.id&&h.blocked.start<=t&&t<h.blocked.stop)
        .reduce((n,h)=>n+h.units,0);
      if(count+held>pool.units)return false;
    }
  }
  return true;
}
function score(plan,prior){
  const out=empty();
  for(let i=0;i<jobs.length;i++){
    const p=plan[i],j=jobs[i];if(prior&&prior[i]&&!same(prior[i],p))out.changed_prior++;
    if(p){out["tier"+j.priority]++;out.total_shift+=Math.abs(p.start-j.meeting.preferred);}
  }
  return out;
}
function churn(a,b){
  let added=0,removed=0,moved=0;
  for(let i=0;i<a.length;i++){
    if(!a[i]&&b[i])added++;else if(a[i]&&!b[i])removed++;
    else if(a[i]&&b[i]&&!same(a[i],b[i]))moved++;
  }
  return {moved,removed,added};
}
const churnTotal=q=>q.moved+q.removed+q.added;
function bestOf(plans,prior){
  let best=null,ties=[];
  for(const p of plans){
    const s=score(p,prior);
    if(!best||compare(s,best)>0){best=s;ties=[p];}
    else if(compare(s,best)===0)ties.push(p);
  }
  assert.ok(best);
  return {best,ties};
}
const domain=jobs.reduce((out,j)=>out.flatMap(p=>options(j).map(x=>[...p,x])),[[]]);
assert.equal(domain.length,3600);
const worldSets=data.scenarios.map(sc=>domain.filter(p=>feasible(p,sc)));
assert.deepEqual(worldSets.map(x=>x.length),[1521,1521,529,1326,897]);
const commonSet=domain.filter(p=>data.scenarios.every(sc=>feasible(p,sc)));
assert.equal(commonSet.length,460);
const common=bestOf(commonSet);
assert.equal(common.ties.length,4);
const expected=new Map();
for(const prior of common.ties){
  let worst=null,max=0;
  const worlds=worldSets.map(plans=>{
    const {best,ties}=bestOf(plans,prior);
    const least=Math.min(...ties.map(p=>churnTotal(churn(prior,p))));
    if(!worst||compare(worst,best)>0)worst=best;
    max=Math.max(max,least);
    return {score:best,least,ties};
  });
  expected.set(key(prior),{worst,max,worlds});
}
assert.deepEqual([...expected.values()].map(x=>x.max).sort((a,b)=>a-b),[2,3,3,4]);
function decode(plan){
  const byId=new Map(plan.placements.map(p=>[p.request_id,p]));
  assert.equal(byId.size,plan.placements.length);
  assert.deepEqual([...byId.keys(),...plan.unplaced].sort(),jobs.map(j=>j.id).sort());
  return jobs.map(job=>{
    const p=byId.get(job.id);if(!p)return null;
    assert.deepEqual(p.resources,job.resources);assert.deepEqual(p.pool_demands,job.pool_demands);
    const result={room_id:p.room_id,start:p.start_minute,stop:p.stop_minute};
    assert.ok(options(job).some(q=>same(q,result)));return result;
  });
}
fs.writeFileSync(input,raw);
const text=run(["plan-batch-joint-recourse","--json",input]).stdout;
const report=JSON.parse(text);assert.equal(report.version,10);assert.equal(report.status,"certified");
assert.equal(report.source_sha256,crypto.createHash("sha256").update(raw).digest("hex"));
assert.deepEqual(report.common.objective,common.best);
assert.equal(report.evaluated.length,4);
const actual=new Set();
for(const row of report.evaluated){
  const p=decode(row.plan),k=key(p),e=expected.get(k);
  assert.ok(e&&!actual.has(k));actual.add(k);
  assert.deepEqual(row.worst,e.worst);assert.equal(row.max_churn,e.max);
  assert.equal(row.plan.total_shift_minutes,common.best.total_shift);
}
assert.equal(actual.size,expected.size);
const selected=decode(report.common.plan),sel=expected.get(key(selected));
assert.ok(sel);assert.equal(report.max_churn,2);assert.equal(sel.max,2);
assert.deepEqual(report.worst,sel.worst);
assert.deepEqual(report.worlds.map(x=>x.id),data.scenarios.map(x=>x.id).sort());
for(const w of report.worlds){
  const i=data.scenarios.findIndex(s=>s.id===w.id),ref=sel.worlds[i];
  const p=decode(w.result.plan);
  assert.ok(feasible(p,data.scenarios[i]));
  assert.deepEqual(w.result.objective,score(p,selected));
  assert.deepEqual(w.result.objective,ref.score);
  assert.equal(w.result.plan.total_shift_minutes,ref.score.total_shift);
  assert.equal(churnTotal(churn(selected,p)),ref.least);
  assert.deepEqual(w.churn,churn(selected,p));
}
const used=report.total_visited;
assert.equal(used,report.common.effort.visited+report.evaluated.reduce((n,x)=>n+x.visited,0));
fs.writeFileSync(receipt,text);
assert.match(run(["verify-batch-joint-recourse",input,receipt]).stdout,/exact canonical campaign replay matched/);
const short={...data,state_limit:used-1};fs.writeFileSync(input,JSON.stringify(short));
assert.equal(JSON.parse(run(["plan-batch-joint-recourse","--json",input],4).stderr).status,"uncertified");
const exact={...data,state_limit:used};fs.writeFileSync(input,JSON.stringify(exact));
const again=JSON.parse(run(["plan-batch-joint-recourse","--json",input]).stdout);
assert.deepEqual({...again,source_sha256:null},{...report,source_sha256:null});
console.log("Joint recourse scale: 8 requests, 5 worlds, 3600 independent placement vectors, 4 common optima, churn [2,3,3,4], selected 2; "+used+" states, exact fuel and replay passed.");
