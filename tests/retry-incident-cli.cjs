const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const [root, scratch, binary] = process.argv.slice(2);
const fixture = JSON.parse(fs.readFileSync(path.join(root, "examples/room-closures.json")));
const template = JSON.parse(fs.readFileSync(path.join(root, "examples/next-incident.json")));
let checks = 0;

function write(name, data) {
  const file = path.join(scratch, name);
  fs.writeFileSync(file, JSON.stringify(data));
  return file;
}

function run(...args) {
  const result = spawnSync("sh", [path.join(root, "tools/run-cli.sh"), binary, ...args],
    { cwd: scratch, encoding: "utf8", timeout: 10000, killSignal: "SIGKILL" });
  if (result.error) throw result.error;
  return result;
}

function output(code, ...args) {
  const result = run(...args);
  assert.equal(result.status, code, result.stderr);
  const diagnostic = code === 2 || code === 4;
  assert.equal(diagnostic ? result.stdout : result.stderr, "");
  checks++;
  return JSON.parse(diagnostic ? result.stderr : result.stdout);
}

const first = write("first.json", fixture);
const firstReport = write("first-report.json", output(3, "repair-room-closures", first));
const previous = output(3, "apply-room-closures", first, firstReport);
assert.deepEqual(previous.unplaced.map(row => row.id), ["talk"]);
previous.unplaced.push({...previous.unplaced[0], id: "another-talk", room_id: "Removed Room"});
const spec = JSON.parse(fs.readFileSync(path.join(root, "examples/retry-incident.json")));
assert.deepEqual(spec, {...template, version: 8, retry_ids: ["talk"]});

function plan(code, incident, saved = previous) {
  const request = write("retry.json", incident);
  const snapshot = write("previous.json", saved);
  const report = output(code, "repair-room-closures-with-retries", request, snapshot);
  assert.equal(fs.readFileSync(request, "utf8"), JSON.stringify(incident));
  assert.equal(fs.readFileSync(snapshot, "utf8"), JSON.stringify(saved));
  assert.equal(report.version, 5);
  return report;
}

const solved = plan(0, spec);
assert.equal(solved.status, "complete");
assert.deepEqual(solved.displaced, ["workshop"]);
assert.deepEqual(solved.retried, ["talk"]);
assert.deepEqual(solved.deferred_not_selected, ["another-talk"]);
assert.deepEqual(solved.plan.unplaced, []);
assert.deepEqual(solved.plan.placements, [
  {request_id:"talk", room_id:"Alder", start_minute:605, stop_minute:615, resources:[]},
  {request_id:"workshop", room_id:"Birch", start_minute:605, stop_minute:625, resources:["camera"]},
]);
assert.equal(solved.plan.total_shift_minutes, 35);
assert(solved.retained.some(row => row.request_id === "filming"));
const removedOriginalRoom = {...previous, unplaced: previous.unplaced.map(
  row => row.id === "talk" ? {...row, room_id:"Removed Room"} : row)};
assert.deepEqual(plan(0, spec, removedOriginalRoom), solved);

const both = {...spec, retry_ids: ["talk", "another-talk"]};
const bothReport = plan(3, both);
assert.deepEqual(bothReport.retried, ["another-talk", "talk"]);
assert.deepEqual(bothReport.deferred_not_selected, []);
assert.deepEqual(bothReport, plan(3, {...both, retry_ids: [...both.retry_ids].reverse()}));

const stillClosed = {...spec, closures: [...spec.closures,
  {room_id:"Birch", blocked:{start:605, stop:615}},
  {room_id:"Alder", blocked:{start:605, stop:615}}]};
const partial = plan(3, stillClosed);
assert.equal(partial.status, "partial");
assert.deepEqual(partial.plan.unplaced, ["talk", "workshop"]);
assert.deepEqual(partial.deferred_not_selected, ["another-talk"]);
assert.equal(partial.omissions.find(row => row.request_id === "talk").reason, "no-room-time");

const exhausted = plan(4, {...spec, state_limit: 1});
assert.equal(exhausted.status, "uncertified");
assert(!Object.hasOwn(exhausted, "plan"));

function invalid(incident, diagnostic, saved = previous) {
  const rejected = plan(2, incident, saved);
  assert.equal(rejected.status, "invalid");
  assert.match(rejected.reason, diagnostic);
  assert(!Object.hasOwn(rejected, "plan"));
}

invalid({...spec, retry_ids: ["workshop"]}, /not a deferred meeting: workshop/);
invalid({...spec, retry_ids: ["missing"]}, /not a deferred meeting: missing/);
invalid({...spec, retry_ids: ["talk", "talk"]}, /duplicate retry ID: talk/);
invalid({...spec, retry_ids: []}, /retry_ids must contain at least one/);
invalid({...spec, retry_ids: undefined}, /retry_ids is required/);
invalid({...spec, retry_ids: [1]}, /retry_ids/);
invalid({...spec, version: 7}, /version 8/);
invalid({...spec, timetable: []}, /must omit timetable/);
invalid({...spec, closure: spec.closures[0]}, /must not include the singular closure field/);
invalid(spec, /duplicate booking IDs/, {...previous, unplaced: [previous.timetable[0]]});
invalid(spec, /status does not match/, {...previous, status: "complete"});
const ordinary = output(2, "repair-room-closures", write("v7-with-retry.json", {...fixture, retry_ids:["talk"]}));
assert.equal(ordinary.version, 4);
assert.match(ordinary.reason, /retry_ids/);
const oldPrepare = run("prepare-next-incident", write("old-spec.json", {...template, retry_ids:["talk"]}),
  write("old-snapshot.json", previous));
assert.equal(oldPrepare.status, 2);
assert.equal(oldPrepare.stdout, "");
assert.match(oldPrepare.stderr, /retry_ids/);
checks++;

const unsupported = run("verify-room-closures", first, write("v5-report.json", solved));
assert.equal(unsupported.status, 2);
assert.equal(unsupported.stdout, "");
assert.match(unsupported.stderr, /unsupported room closure report version: 5/);
checks++;

const missing = output(2, "repair-room-closures-with-retries", write("valid.json", spec),
  path.join(scratch, "missing.json"));
assert.equal(missing.version, 5);
assert.match(missing.reason, /not a readable regular file/);
console.log(`Passed ${checks} deferred retry CLI checks`);
