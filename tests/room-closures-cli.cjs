/* Exercise versioned multi-room inputs through the installed CLI entry point. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const [root, scratch, binary] = process.argv.slice(2);
const inputPath = path.join(scratch, "multi-closure.json");
const reportPath = path.join(scratch, "multi-closure-report.json");
const sample = JSON.parse(fs.readFileSync(path.join(root, "examples", "room-closures.json"), "utf8"));
const span = (start, stop) => ({ start, stop });
const closure = (room_id, start, stop) => ({ room_id, blocked: span(start, stop) });
let checks = 0;

function run(...args) {
  const result = spawnSync("sh", [path.join(root, "tools", "run-cli.sh"), binary, ...args],
    { cwd: scratch, encoding: "utf8", timeout: 10000, killSignal: "SIGKILL" });
  if (result.error) throw result.error;
  return result;
}
function report(result, code, status) {
  assert.equal(result.status, code, result.stderr);
  const onError = code === 2 || code === 4;
  assert.equal(onError ? result.stdout : result.stderr, "");
  const stream = onError ? result.stderr : result.stdout;
  assert.equal(stream.trim().split("\n").length, 1);
  const value = JSON.parse(stream);
  assert.equal(value.version, 4);
  assert.equal(value.status, status);
  ++checks;
  return value;
}
function modified(fn) {
  const copy = structuredClone(sample);
  fn(copy);
  return copy;
}
function plan(spec, code, status, command = "repair-room-closures") {
  fs.writeFileSync(inputPath, JSON.stringify(spec));
  return report(run(command, inputPath), code, status);
}
function invalid(fn, reason) {
  const bad = plan(modified(fn), 2, "invalid");
  assert.match(bad.reason, reason);
  for (const key of ["plan", "retained", "displaced", "omissions"]) assert.ok(!(key in bad));
}
function verify(spec, saved, code, match) {
  fs.writeFileSync(inputPath, JSON.stringify(spec));
  fs.writeFileSync(reportPath, JSON.stringify(saved));
  const result = run("verify-room-closures", inputPath, reportPath);
  assert.equal(result.status, code, result.stderr);
  assert.equal(code === 0 ? result.stderr : result.stdout, "");
  assert.match(code === 0 ? result.stdout : result.stderr, match);
  ++checks;
}

const joint = plan(sample, 3, "partial");
assert.deepEqual(joint.displaced, ["talk", "workshop"]);
assert.deepEqual(joint.retained.map(b => b.request_id), ["briefing", "cleanup", "filming"]);
assert.deepEqual(joint.plan, {
  placements: [{ request_id: "workshop", room_id: "Birch", start_minute: 640, stop_minute: 660, resources: ["camera"] }],
  unplaced: ["talk"],
  total_shift_minutes: 35,
});
assert.deepEqual(joint.omissions, [{ request_id: "talk", reason: "no-room-time" }]);
const reordered = modified(s => { s.closures.reverse(); s.timetable.reverse(); s.rooms.reverse(); });
assert.deepEqual(plan(reordered, 3, "partial"), joint);
const duplicate = modified(s => s.closures.push(closure("Alder", 615, 630)));
assert.deepEqual(plan(duplicate, 3, "partial").plan, joint.plan);
verify(reordered, joint, 0, /1 rescheduled, 3 retained, total shift 35 minutes/);
verify(modified(s => { s.state_limit = 1; }), joint, 0, /1 rescheduled/);
const lost = structuredClone(joint);
lost.displaced = ["workshop"];
verify(sample, lost, 2, /displaced IDs do not match/);
verify(modified(s => { s.closures = s.closures.filter(c => c.room_id === "Alder"); }),
  joint, 2, /displaced IDs do not match/);
verify(modified(s => { s.closures[1].blocked.stop = 650; }),
  joint, 2, /fixed room booking conflicts with workshop/);

const gap = plan(modified(s => {
  s.rooms = [s.rooms[0]];
  s.timetable = [s.timetable[1]];
  s.timetable[0].window = span(605, 670);
  s.closures = [closure("Alder", 600, 630), closure("Alder", 650, 675)];
  s.equipment_bookings = [];
}), 0, "complete");
assert.deepEqual(gap.plan.placements, [
  { request_id: "workshop", room_id: "Alder", start_minute: 630, stop_minute: 650, resources: ["camera"] },
]);

const unaffected = plan(modified(s => { s.closures = [closure("Cedar", 600, 625), closure("Cedar", 640, 650)]; }),
  0, "complete");
assert.deepEqual(unaffected.displaced, []);
assert.equal(unaffected.retained.length, 5);
const exhausted = plan(modified(s => { s.state_limit = 1; }), 4, "uncertified");
assert.equal(exhausted.effort.visited, 1);
for (const key of ["plan", "retained", "displaced"]) assert.ok(!(key in exhausted));
verify(sample, exhausted, 2, /status must be complete or partial/);

invalid(s => { s.closures = []; }, /closures.*at least one/);
invalid(s => { delete s.closures; }, /\$\.closures is required/);
invalid(s => { s.closures = {}; }, /\$\.closures must be an array/);
invalid(s => { s.closures[1].blocked.start = 0.5; }, /closures\[1\]\.blocked\.start/);
invalid(s => { s.closures[1] = closure("Birch", 620, 620); }, /closures\[1\]\.blocked.*invalid closure interval/);
invalid(s => { s.closures.push(closure("Unknown", 2, 3)); }, /unknown closed room: Unknown/);
invalid(s => { s.closure = s.closures[0]; }, /must not include.*closure/);
invalid(s => { s.version = 6; }, /unsupported multi-room closure schedule version: 6/);
assert.match(plan(sample, 2, "invalid", "repair-room-closure").reason, /unsupported room closure schedule version: 7/);
assert.match(report(run("repair-room-closures", inputPath, inputPath), 2, "invalid").reason, /Usage/);
console.log(`Passed ${checks} multi-room closure CLI checks`);
