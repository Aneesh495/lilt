const el=id=>document.getElementById(id);
const node=(tag,text,cls)=>{const e=document.createElement(tag);e.textContent=String(text??'');if(cls)e.className=cls;return e;};
let payload,stage=0,selected='workshop';
const labels=['Original timetable','First closure repair','Selected retry'];
const explain=['Original source timetable; overlays show the pending first incident. No repairs applied.','Actual native partial result: the workshop moves, both talks remain deferred.','Actual native retry result: talk is restored; second-talk was not selected.'];
const hr=m=>String(Math.floor(m/60)).padStart(2,'0')+':'+String(m%60).padStart(2,'0');
const span=s=>hr(s.start)+'–'+hr(s.stop);
function context(){
 const [initial,firstReport,first,retry,secondReport,final]=payload.records.map(x=>x.data);
 const snapshot=stage===0?{status:'original',timetable:initial.timetable,unplaced:[],total_shift_minutes:0}:stage===1?first:final;
 const incident=stage===2?retry:initial,report=stage===0?null:stage===1?firstReport:secondReport;
 const prior=stage===2?first.timetable:initial.timetable;
 return {snapshot,incident,report,prior};
}
function fact(container,title,msg){const row=node('div','','fact');row.append(node('b',title),node('code',msg));container.append(row);}
function empty(container,msg){container.append(node('p',msg,'empty'));}
function isMoved(row,prior){const old=prior.find(x=>x.id===row.id);return stage!==0&&(!old||old.room_id!==row.room_id||old.slot.start!==row.slot.start||old.slot.stop!==row.slot.stop);}
function trackPos(e,s,min,max){e.style.left=(100*(s.start-min)/(max-min))+'%';e.style.width=(100*(s.stop-s.start)/(max-min))+'%';}
function draw(){
 const {snapshot,incident,report,prior}=context();
 el('state').textContent=snapshot.status;el('counts').textContent=snapshot.timetable.length+' scheduled · '+snapshot.unplaced.length+' deferred';
 el('stageText').textContent=explain[stage];
 for(const b of document.querySelectorAll('[data-stage]'))b.setAttribute('aria-pressed',String(Number(b.dataset.stage)===stage));
 if(![...snapshot.timetable,...snapshot.unplaced].some(r=>r.id===selected))selected=snapshot.timetable[0]?.id??null;
 const area=el('timeline');area.replaceChildren();const scroll=node('div','','timeline-scroll');scroll.tabIndex=0;scroll.setAttribute('aria-label','Scrollable room timeline');const inner=node('div','','timeline-inner');scroll.append(inner);area.append(scroll);
 const spans=[...snapshot.timetable.map(r=>r.slot),...incident.closures.map(c=>c.blocked),...incident.rooms.flatMap(r=>r.blocked)];
 const min=Math.floor(Math.min(...spans.map(s=>s.start))/15)*15, max=Math.ceil(Math.max(...spans.map(s=>s.stop))/15)*15;
 const axis=node('div','','axis'),ticks=node('div','','ticks');axis.append(node('span','Room'),ticks);for(let i=min;i<=max;i+=15)ticks.append(node('span',hr(i)));inner.append(axis);
 for(const room of incident.rooms){
  const lane=node('div','','lane'),row=node('div','','roomrow'),label=node('div',room.id,'roomlabel');label.append(node('small',room.seats+' seats'));row.append(label,lane);inner.append(row);
  for(const s of room.blocked){const b=node('div','','band fixed');trackPos(b,s,min,max);b.title='Existing blocked '+span(s);lane.append(b);}
  for(const c of incident.closures.filter(c=>c.room_id===room.id)){const b=node('div','','band closure');trackPos(b,c.blocked,min,max);b.title='Declared closure '+span(c.blocked);lane.append(b);}
  for(const meeting of snapshot.timetable.filter(r=>r.room_id===room.id)){
   const b=node('button',meeting.id,'meeting'+(isMoved(meeting,prior)?' moved':''));b.type='button';b.dataset.meeting=meeting.id;b.setAttribute('aria-label',meeting.id+' in '+room.id+' '+span(meeting.slot));b.setAttribute('aria-pressed',String(meeting.id===selected));b.title=meeting.id+' · '+span(meeting.slot);trackPos(b,meeting.slot,min,max);b.onclick=()=>{selected=meeting.id;inspect();};lane.append(b);
  }
 }
 const deferred=el('deferred');deferred.replaceChildren();for(const r of snapshot.unplaced){const b=node('button',r.id,'deferred-card');b.type='button';b.dataset.meeting=r.id;b.setAttribute('aria-pressed',String(r.id===selected));b.append(node('span','Original '+r.room_id+' · '+span(r.slot)));b.onclick=()=>{selected=r.id;inspect();};deferred.append(b);}
 if(!snapshot.unplaced.length)empty(deferred,'No deferred records in this snapshot.');
 el('reportStatus').textContent=report?'Solver report: '+report.status:'Before solver';
 const metrics=el('metrics'),changes=el('changes');metrics.replaceChildren();changes.replaceChildren();
 for(const [name,value] of [['SCHEDULED',snapshot.timetable.length],['DEFERRED',snapshot.unplaced.length],['SHIFT MINUTES',snapshot.total_shift_minutes??0]]){const card=node('div','');card.append(node('small',name),node('strong',value));metrics.append(card);}
 if(report){fact(changes,'Native search effort',report.effort.visited+' visited · '+report.effort.pruned+' pruned');fact(changes,'Displaced',report.displaced.join(', ')||'none');fact(changes,'Retained records',report.retained.length);if(report.retried)fact(changes,'Explicit retry',report.retried.join(', ')||'none');if(report.deferred_not_selected)fact(changes,'Deferred, not selected',report.deferred_not_selected.join(', ')||'none');for(const omission of report.omissions)fact(changes,omission.request_id,omission.reason);}
 else empty(changes,'The source input is displayed unchanged. Select a repair stage to inspect the native certificate.');
 inspect();
}
function inspect(){
 const {snapshot,report,prior}=context(),d=el('detail');d.replaceChildren();
 for(const b of document.querySelectorAll('[data-meeting]'))b.setAttribute('aria-pressed',String(b.dataset.meeting===selected));
 const meeting=[...snapshot.timetable,...snapshot.unplaced].find(r=>r.id===selected);
 if(!meeting){empty(d,'No record selected.');return;}
 const deferred=snapshot.unplaced.some(r=>r.id===selected),old=prior.find(r=>r.id===selected);
 fact(d,meeting.id,deferred?'Deferred; original booking retained in backlog':isMoved(meeting,prior)?'Moved or restored':'Original / unchanged');
 fact(d,deferred?'Former room and time':'Room and time',meeting.room_id+' · '+span(meeting.slot));
 if(old&&isMoved(meeting,prior))fact(d,'Previous assignment',old.room_id+' · '+span(old.slot));
 fact(d,'Allowed window',span(meeting.window));fact(d,'Attendees',meeting.attendees);
 fact(d,'Equipment',meeting.equipment.join(', ')||'none');fact(d,'Portable resources',meeting.resources.join(', ')||'none');
 const omission=report?.omissions.find(r=>r.request_id===meeting.id);
 if(omission)fact(d,'Native omission reason',omission.reason);
 if(report?.deferred_not_selected?.includes(meeting.id))fact(d,'Native retry decision','Deferred; not selected for this retry');
}
function download(name,data){const u=URL.createObjectURL(new Blob([JSON.stringify(data,null,2)+'\n'],{type:'application/json'}));const a=node('a','');a.href=u;a.download=name;document.body.append(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(u),1000);}
async function start(){
 try{
  const r=await fetch('./evidence.json');if(!r.ok)throw new Error('Native evidence unavailable');
  payload=await r.json();if(payload.records.length!==6)throw new Error('Incomplete evidence');
  document.body.dataset.revision=payload.revision;el('source').textContent='Source '+payload.revision.slice(0,12);
  for(const b of document.querySelectorAll('[data-stage]'))b.onclick=()=>{stage=Number(b.dataset.stage);draw();};
  el('download').onclick=()=>{const {snapshot,incident,report}=context();download('lilt-stage-'+stage+'.json',{revision:payload.revision,stage:labels[stage],snapshot,incident,report});};
  el('downloadAll').onclick=()=>download('lilt-verified-records.json',payload);
  draw();
 }catch(e){el('stageText').classList.add('error');el('stageText').textContent='Could not load the native replay: '+e.message;}
}
start();
