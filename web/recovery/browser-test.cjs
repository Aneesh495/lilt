const assert=require('node:assert/strict'),fs=require('node:fs/promises'),http=require('node:http'),path=require('node:path'),crypto=require('node:crypto');
const {chromium}=require('playwright');
async function main(){
 let base=process.argv[2],server;const revision=process.argv[3];
 if(!base.startsWith('https://')){
  const root=path.resolve(base),types={'.html':'text/html','.js':'text/javascript','.css':'text/css','.json':'application/json'};
  const files={'/':'index.html','/index.html':'index.html','/app.js':'app.js','/style.css':'style.css','/evidence.json':'evidence.json'};
  server=http.createServer(async(req,res)=>{const name=files[new URL(req.url,'http://localhost').pathname];if(!name){res.writeHead(404).end();return;}try{const b=await fs.readFile(path.join(root,name));res.writeHead(200,{'content-type':types[path.extname(name)]});res.end(b);}catch{res.writeHead(404).end();}});
  await new Promise(r=>server.listen(0,'127.0.0.1',r));base='http://127.0.0.1:'+server.address().port+'/';
 }
 const browser=await chromium.launch({headless:true});
 try{
  const page=await browser.newPage({viewport:{width:1280,height:720},acceptDownloads:true}),errors=[],requests=[];
  page.on('pageerror',e=>errors.push(e.message));page.on('request',r=>requests.push(r.url()));
  await page.goto(base);await page.waitForFunction(v=>document.body.dataset.revision===v,revision,{timeout:45000});
  const get=id=>page.locator('#'+id);
  assert.equal(await get('state').innerText(),'original');assert.match(await get('counts').innerText(),/6 scheduled · 0 deferred/);
  await page.locator('[data-stage="1"]').click();assert.equal(await get('state').innerText(),'partial');assert.match(await get('counts').innerText(),/4 scheduled · 2 deferred/);
  await page.locator('.meeting[data-meeting="workshop"]').click();assert.match(await get('detail').innerText(),/Birch/);
  await page.locator('.deferred-card[data-meeting="talk"]').click();assert.match(await get('detail').innerText(),/Deferred/);
  await page.locator('[data-stage="2"]').click();assert.match(await get('counts').innerText(),/5 scheduled · 1 deferred/);
  assert.match(await get('reportStatus').innerText(),/complete/);assert.match(await get('changes').innerText(),/Deferred, not selected[\s\S]*second-talk/);
  await page.locator('.meeting[data-meeting="talk"]').click();assert.match(await get('detail').innerText(),/Alder · 10:05–10:15/);
  await page.locator('.deferred-card[data-meeting="second-talk"]').click();assert.match(await get('detail').innerText(),/not selected for this retry/);
  const event=page.waitForEvent('download');await get('downloadAll').click();const artifact=await event;const payload=JSON.parse(await fs.readFile(await artifact.path(),'utf8'));
  assert.equal(payload.revision,revision);assert.equal(payload.records.length,6);
  for(const r of payload.records){assert.equal(crypto.createHash('sha256').update(r.raw,'utf8').digest('hex'),r.sha256);assert.deepEqual(JSON.parse(r.raw),r.data);}
  await page.setViewportSize({width:390,height:844});await page.waitForFunction(()=>document.documentElement.scrollWidth<=innerWidth);
  assert.ok(await page.locator('.timeline-scroll').isVisible());assert.deepEqual(errors,[]);
  assert.ok(requests.every(url=>url.startsWith(base)||url.startsWith('blob:')));
  console.log('Actual native Pyret evidence: initial/partial/retry timeline, moved workshop, selected talk, deferred second talk, six exact receipt hashes, export and mobile.');
 }finally{await browser.close();if(server)await new Promise(r=>server.close(r));}
}
main().catch(e=>{console.error(e);process.exit(1);});
