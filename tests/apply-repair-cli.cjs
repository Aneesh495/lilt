/* Drive the public CLI against saved plans; inputs must never be changed. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const [root, scratch, binary] = process.argv.slice(2);
const timetablePath = path.join(scratch, "original.json");
const reportPath = path.join(scratch, "saved.json");
const fixture = JSON.parse(fs.readFileSync(path.join(root, "examples", "room-closures.json"), "utf8"));
let checks = 0;

function run(...args) {
  const result = spawnSync("sh", [path.join(root, "tools", "run-cli.sh"), binary, ...args],
    { cwd: scratch, encoding: "utf8", timeout: 10000, killSignal: "SIGKILL" });
  if (result.error) throw result.error;
  return result;
}

function repair(original, exit) {
  fs.writeFileSync(timetablePath, JSON.stringify(original));
  const result = run("repair-room-closures", timetablePath);
  assert.equal(result.status, exit, result.stderr);
  return JSON.parse(exit === 4 ? result.stderr : result.stdout);
}

function apply(original, report, exit, reason) {
  const originalBytes = JSON.stringify(original);
  const reportBytes = JSON.stringify(report);
  fs.writeFileSync(timetablePath, originalBytes);
  fs.writeFileSync(reportPath, reportBytes);
  const result = run("apply-room-closures", timetablePath, reportPath);
  assert.equal(result.status, exit, result.stderr);
  assert.equal(fs.readFileSync(timetablePath, "utf8"), originalBytes);
  assert.equal(fs.readFileSync(reportPath, "utf8"), reportBytes);
  if (exit === 2) {
    assert.equal(result.stdout, "");
    const issue = JSON.parse(result.stderr);
    assert.deepEqual(Object.keys(issue).sort(), ["kind", "reason", "status", "version"]);
    assert.equal(issue.kind, "lilt-timetable-snapshot");
    assert.equal(issue.version, 1);
    assert.equal(issue.status, "invalid");
    assert.match(issue.reason, reason);
  } else {
    assert.equal(result.stderr, "");
  }
  checks++;
  return result.stdout;
}

const partial = repair(fixture, 3);
const applied = apply(fixture, partial, 3);
const byId = id => fixture.timetable.find(b => b.id === id);
assert.deepEqual(JSON.parse(applied), {
  kind: "lilt-timetable-snapshot", version: 1, status: "partial",
  total_shift_minutes: 35,
  timetable: [byId("briefing"), byId("cleanup"), byId("filming"),
    {...byId("workshop"), room_id: "Birch", slot: {start: 640, stop: 660}}],
  unplaced: [byId("talk")],
});

const shuffled = structuredClone(fixture);
for (const key of ["closures", "timetable", "rooms"]) shuffled[key].reverse();
shuffled.state_limit = 1;
const permutedReport = structuredClone(partial);
permutedReport.displaced.reverse();
permutedReport.retained.reverse();
assert.equal(apply(shuffled, permutedReport, 3), applied);

const alternative = structuredClone(partial);
const move = alternative.plan.placements[0];
move.start_minute = 665;
move.stop_minute = 685;
alternative.plan.total_shift_minutes = 60;
const accepted = JSON.parse(apply(fixture, alternative, 3));
assert.equal(accepted.total_shift_minutes, 60);
assert.deepEqual(accepted.timetable.find(b => b.id === "workshop").slot, {start: 665, stop: 685});

const noDisplacement = structuredClone(fixture);
noDisplacement.closures = [{room_id: "Alder", blocked: {start: 700, stop: 710}}];
const complete = JSON.parse(apply(noDisplacement, repair(noDisplacement, 0), 0));
assert.equal(complete.status, "complete");
assert.equal(complete.total_shift_minutes, 0);
assert.deepEqual(complete.timetable, ["briefing", "cleanup", "filming", "talk", "workshop"].map(byId));
assert.deepEqual(complete.unplaced, []);

const emptyInput = {...noDisplacement, timetable: []};
const empty = JSON.parse(apply(emptyInput, repair(emptyInput, 0), 0));
assert.deepEqual(empty.timetable, []);
assert.deepEqual(empty.unplaced, []);

const escaped = structuredClone(fixture);
escaped.timetable.find(b => b.id === "filming").id = 'film "A" \\ 音';
const escapedResult = JSON.parse(apply(escaped, repair(escaped, 3), 3));
assert(escapedResult.timetable.some(b => b.id === 'film "A" \\ 音'));

apply(noDisplacement, partial, 2, /displaced IDs do not match/);
apply(fixture, repair({...fixture, state_limit: 1}, 4), 2, /status must be complete or partial/);
for (const [change, expected] of [
  [p => p.retained.pop(), /retained allocations do not match/],
  [p => p.plan.placements[0].resources.pop(), /resource claims do not match/],
  [p => p.plan.total_shift_minutes++, /reported shift does not match/],
  [p => { const item = p.plan.placements[0]; item.start_minute = 645; item.stop_minute = 665;
    p.plan.total_shift_minutes = 40; }, /fixed equipment booking conflicts/],
  [p => { p.status = "complete"; }, /status does not match/],
  [p => { p.version = 3; }, /unsupported room closure report version/],
]) {
  const copy = structuredClone(partial);
  change(copy);
  apply(fixture, copy, 2, expected);
}
apply({...fixture, version: 6}, partial, 2, /unsupported multi-room closure schedule version/);

for (const [args, expected] of [
  [[timetablePath], /Usage/],
  [[timetablePath, reportPath, "extra"], /Usage/],
  [[timetablePath, path.join(scratch, "missing.json")], /not a readable regular file/],
  [[scratch, reportPath], /not a readable regular file/],
]) {
  const result = run("apply-room-closures", ...args);
  assert.equal(result.status, 2);
  assert.equal(result.stdout, "");
  assert.match(JSON.parse(result.stderr).reason, expected);
  checks++;
}
function save(destination, expectedExit, reason) {
  const beforeOriginal = fs.readFileSync(timetablePath);
  const beforeReport = fs.readFileSync(reportPath);
  const result = run("apply-room-closures", timetablePath, reportPath, "--output", destination);
  assert.equal(result.status, expectedExit, result.stderr);
  assert.equal(result.stdout, "");
  assert.deepEqual(fs.readFileSync(timetablePath), beforeOriginal);
  assert.deepEqual(fs.readFileSync(reportPath), beforeReport);
  if (reason) {
    const issue = JSON.parse(result.stderr);
    assert.equal(issue.kind, "lilt-timetable-snapshot");
    assert.equal(issue.version, 1);
    assert.equal(issue.status, "invalid");
    assert.match(issue.reason, reason);
  } else {
    assert.equal(result.stderr, "");
  }
  assert(!fs.readdirSync(scratch).some(entry => entry.startsWith(".lilt-output-")));
  checks++;
}

apply(fixture, partial, 3);
const saved = "snapshot with spaces.json";
const savedPath = path.join(scratch, saved);
save(saved, 3);
assert.equal(fs.readFileSync(savedPath, "utf8"), applied);
assert.equal(fs.statSync(savedPath).mode & 0o777, 0o600);
save(saved, 2, /output already exists/);
assert.equal(fs.readFileSync(savedPath, "utf8"), applied);
save(timetablePath, 2, /output already exists/);
save(reportPath, 2, /output already exists/);
const linked = path.join(scratch, "linked.json");
fs.symlinkSync(savedPath, linked);
save(linked, 2, /output already exists/);
assert.equal(fs.readlinkSync(linked), savedPath);
const missing = path.join(scratch, "missing-parent");
save(path.join(missing, "snapshot.json"), 2, /cannot write output/);
assert(!fs.existsSync(missing));

const legalCompleteReport = repair(noDisplacement, 0);
const legalCompleteOutput = apply(noDisplacement, legalCompleteReport, 0);
const fullSave = path.join(scratch, "complete.json");
save(fullSave, 0);
assert.equal(fs.readFileSync(fullSave, "utf8"), legalCompleteOutput);

const invalidReport = structuredClone(legalCompleteReport);
invalidReport.version = 3;
fs.writeFileSync(reportPath, JSON.stringify(invalidReport));
const rejected = path.join(scratch, "rejected.json");
save(rejected, 2, /unsupported room closure report version/);
assert(!fs.existsSync(rejected));

for (const options of [["--output"], ["--out", "x.json"], ["--output", "x.json", "extra"]]) {
  const result = run("apply-room-closures", timetablePath, reportPath, ...options);
  assert.equal(result.status, 2);
  assert.equal(result.stdout, "");
  assert.match(JSON.parse(result.stderr).reason, /Usage/);
  assert(!fs.existsSync(path.join(scratch, "x.json")));
  checks++;
}
console.log(`Passed ${checks} saved repair snapshot CLI checks`);
