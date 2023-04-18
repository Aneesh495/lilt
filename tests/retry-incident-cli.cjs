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
const verify = "verify-room-closures-with-retries";
const apply = "apply-room-closures-with-retries";

function savedRun(command, incident, saved, report) {
  const values = [incident, saved, report];
  const files = values.map((value, i) => write(`saved-input-${i}.json`, value));
  const result = run(command, ...files);
  for (let i = 0; i < files.length; i++) {
    assert.equal(fs.readFileSync(files[i], "utf8"), JSON.stringify(values[i]));
  }
  checks++;
  return result;
}

function verifySaved(incident, saved, report) {
  const result = savedRun(verify, incident, saved, report);
  assert.equal(result.status, 0, result.stderr);
  assert.equal(result.stderr, "");
  return result.stdout;
}

function applySaved(code, incident, saved, report) {
  const result = savedRun(apply, incident, saved, report);
  assert.equal(result.status, code, result.stderr);
  assert.equal(result.stderr, "");
  const projection = JSON.parse(result.stdout);
  assert.equal(projection.kind, "lilt-timetable-snapshot");
  assert.equal(projection.version, 1);
  return projection;
}

const noSearch = {...spec, state_limit: 1};
assert.match(verifySaved(noSearch, previous, solved), /2 rescheduled, 3 retained, total shift 35 minutes/);
const next = applySaved(3, noSearch, previous, solved);
assert.equal(next.status, "partial");
assert.equal(next.total_shift_minutes, 35);
assert.deepEqual(next.unplaced, [previous.unplaced.find(row => row.id === "another-talk")]);
const talk = next.timetable.find(row => row.id === "talk");
assert.equal(talk.room_id, "Alder");
assert.deepEqual(talk.slot, {start:605, stop:615});
assert.deepEqual(talk.window, previous.unplaced[0].window);
for (const id of ["briefing", "cleanup", "filming"]) {
  assert.deepEqual(next.timetable.find(row => row.id === id), previous.timetable.find(row => row.id === id));
}

// Capacity can return without a new outage. Still use the saved report
// verifier, and ensure it cannot disguise a displaced active booking.
const retryOnly = {...spec, closures: []};
const retryOnlyReport = plan(0, retryOnly);
assert.deepEqual(retryOnlyReport.displaced, []);
assert.deepEqual(retryOnlyReport.retried, ["talk"]);
assert.deepEqual(retryOnlyReport.deferred_not_selected, ["another-talk"]);
assert.deepEqual(retryOnlyReport.plan.placements, [
  {request_id:"talk", room_id:"Alder", start_minute:605, stop_minute:615, resources:[]},
]);
assert.equal(retryOnlyReport.plan.total_shift_minutes, 0);
assert.match(verifySaved({...retryOnly, state_limit:1}, previous, retryOnlyReport),
  /1 rescheduled, 4 retained, total shift 0 minutes/);
const retriedOnly = applySaved(3, retryOnly, previous, retryOnlyReport);
assert.deepEqual(retriedOnly.timetable.filter(row => row.id !== "talk"), previous.timetable);
assert.deepEqual(retriedOnly.unplaced, previous.unplaced.filter(row => row.id === "another-talk"));
refused(altered(retryOnlyReport, r => r.displaced.push("workshop")), /displaced.*do not match/,
  retryOnly, previous);
invalid({...retryOnly, closures:undefined}, /closures is required/);
invalid({...retryOnly, closures:null}, /closures must be/);
const ordinaryWithoutClosure = output(2, "repair-room-closures",
  write("v7-no-closure.json", {...fixture, closures:[]}));
assert.match(ordinaryWithoutClosure.reason, /at least one room closure/);
const nextWithoutClosure = run("prepare-next-incident",
  write("v7-next-no-closure.json", {...template, closures:[]}), write("last-snapshot.json", previous));
assert.equal(nextWithoutClosure.status, 2);
assert.match(nextWithoutClosure.stderr, /at least one room closure/);
checks++;

const oneDeferred = {...previous, unplaced:[previous.unplaced[0]]};
const complete = plan(0, spec, oneDeferred);
const completeSnapshot = applySaved(0, spec, oneDeferred, complete);
assert.equal(completeSnapshot.status, "complete");
assert.deepEqual(completeSnapshot.unplaced, []);
assert.deepEqual(completeSnapshot.timetable, next.timetable);
const later = applySaved(3, stillClosed, previous, partial);
assert.deepEqual(later.unplaced.map(row => row.id), ["another-talk", "talk", "workshop"]);
assert.match(verifySaved(stillClosed, previous, partial), /0 rescheduled, 3 retained, total shift 0 minutes/);

const nextTemplate = {...template, closures:[{room_id:"Cedar", blocked:{start:1, stop:2}}]};
const prepared = output(0, "prepare-next-incident", write("third.json", nextTemplate), write("third-snapshot.json", next));
assert(prepared.timetable.some(row => row.id === "talk"));
assert(!prepared.timetable.some(row => row.id === "another-talk"));

function altered(report, edit) {
  const copy = structuredClone(report);
  edit(copy);
  return copy;
}

function refused(report, reason, incident = spec, saved = previous) {
  const verification = savedRun(verify, incident, saved, report);
  assert.equal(verification.status, 2, verification.stdout);
  assert.equal(verification.stdout, "");
  assert.match(verification.stderr, reason);
  const application = savedRun(apply, incident, saved, report);
  assert.equal(application.status, 2, application.stdout);
  assert.equal(application.stdout, "");
  const error = JSON.parse(application.stderr);
  assert.equal(error.kind, "lilt-timetable-snapshot");
  assert.equal(error.status, "invalid");
  assert.match(error.reason, reason);
}

refused(exhausted, /status must be complete or partial/);
refused(altered(solved, r => r.version = 4), /unsupported retry report version: 4/);
refused(altered(solved, r => r.retried = ["another-talk"]), /retried.*do not match/);
refused(altered(solved, r => r.retried.push("talk")), /retried.*do not match/);
refused(altered(solved, r => r.displaced.push("talk")), /displaced.*do not match/);
refused(altered(solved, r => r.deferred_not_selected = []), /deferred_not_selected.*do not match/);
refused(altered(solved, r => r.retained[0].start_minute++), /retained.*do not match/);
refused(altered(solved, r => r.plan.placements[1].resources = []), /resource claims do not match/);
refused(altered(solved, r => r.plan.placements[0].request_id = "another-talk"), /unknown request: another-talk/);
refused(altered(solved, r => r.plan.placements.shift()), /missing request: talk/);
refused(altered(solved, r => r.plan.placements[0].room_id = "Birch"), /room overlap/);
refused(altered(solved, r => r.plan.total_shift_minutes++), /reported shift does not match/);
refused(altered(solved, r => r.status = "partial"), /does not match the unplaced list/);
refused(solved, /fixed equipment booking conflicts with workshop/,
  {...spec, equipment_bookings:[...spec.equipment_bookings,
    {resource_id:"camera", blocked:{start:605, stop:606}}]});
refused(solved, /retried.*do not match/, {...spec, retry_ids:["another-talk"]});

const missingSaved = run(apply, write("request.json", spec), write("snapshot.json", previous),
  path.join(scratch, "missing-report.json"));
assert.equal(missingSaved.status, 2);
assert.equal(missingSaved.stdout, "");
assert.match(JSON.parse(missingSaved.stderr).reason, /not a readable regular file/);
const extra = run(verify, write("request.json", spec), write("snapshot.json", previous),
  write("report.json", solved), "unexpected");
assert.equal(extra.status, 2);
assert.equal(extra.stdout, "");
assert.match(extra.stderr, /Usage: lilt/);
checks += 2;

function applyToFile(status, incident, saved, report, target) {
  const values = [incident, saved, report];
  const files = values.map((value, i) => write(`export-input-${i}.json`, value));
  const result = run(apply, ...files, "--output", target);
  assert.equal(result.status, status, result.stderr);
  assert.equal(result.stdout, "");
  for (let i = 0; i < files.length; i++) {
    assert.equal(fs.readFileSync(files[i], "utf8"), JSON.stringify(values[i]));
  }
  checks++;
  return result;
}

const exported = path.join(scratch, "exported-partial.json");
const exportInput = write("export-legacy-input.json", retryOnly);
const exportSnapshot = write("export-legacy-snapshot.json", previous);
const exportReport = write("export-legacy-report.json", retryOnlyReport);
const legacyExport = run(apply, exportInput, exportSnapshot, exportReport);
assert.equal(legacyExport.status, 3, legacyExport.stderr);
assert.equal(applyToFile(3, retryOnly, previous, retryOnlyReport, exported).stderr, "");
assert.equal(fs.readFileSync(exported, "utf8"), legacyExport.stdout);

function refusedFile(incident, saved, report, target, reason) {
  const result = applyToFile(2, incident, saved, report, target);
  const diagnostic = JSON.parse(result.stderr);
  assert.equal(diagnostic.kind, "lilt-timetable-snapshot");
  assert.equal(diagnostic.status, "invalid");
  assert.match(diagnostic.reason, reason);
}

refusedFile(retryOnly, previous, retryOnlyReport, exported, /output already exists/);
assert.equal(fs.readFileSync(exported, "utf8"), legacyExport.stdout);
const liveLink = path.join(scratch, "export-live-link.json");
fs.symlinkSync(exported, liveLink);
refusedFile(retryOnly, previous, retryOnlyReport, liveLink, /output already exists/);
assert(fs.lstatSync(liveLink).isSymbolicLink());
assert.equal(fs.readFileSync(exported, "utf8"), legacyExport.stdout);
const absent = path.join(scratch, "no-referent.json");
const dangling = path.join(scratch, "export-dangling-link.json");
fs.symlinkSync(absent, dangling);
refusedFile(retryOnly, previous, retryOnlyReport, dangling, /output already exists/);
assert(fs.lstatSync(dangling).isSymbolicLink());
assert(!fs.existsSync(absent));
refusedFile(retryOnly, previous, retryOnlyReport, path.join(scratch, "export-input-1.json"),
  /output already exists/);
const invalidDestination = path.join(scratch, "invalid-report-output.json");
refusedFile(retryOnly, previous, altered(retryOnlyReport, row => row.displaced.push("workshop")),
  invalidDestination, /displaced.*do not match/);
assert(!fs.existsSync(invalidDestination));
const missingDirectory = path.join(scratch, "missing-parent");
refusedFile(retryOnly, previous, retryOnlyReport, path.join(missingDirectory, "snapshot.json"),
  /cannot write output/);
assert(!fs.existsSync(missingDirectory));

const exportedComplete = path.join(scratch, "exported-complete.json");
assert.equal(applyToFile(0, spec, oneDeferred, complete, exportedComplete).stderr, "");
assert.deepEqual(JSON.parse(fs.readFileSync(exportedComplete, "utf8")), completeSnapshot);
assert(!fs.readdirSync(scratch).some(name => name.startsWith(".lilt-output-")));

console.log(`Passed ${checks} deferred retry CLI checks`);
