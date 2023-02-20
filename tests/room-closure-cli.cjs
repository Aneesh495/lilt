/* Exercise the same file-based entry point used to repair a room outage. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const [root, scratch, binary] = process.argv.slice(2);
const inputPath = path.join(scratch, "closure.json");
const sample = JSON.parse(fs.readFileSync(path.join(root, "examples", "room-closure.json"), "utf8"));
const span = (start, stop) => ({ start, stop });
const run = (...args) => {
  const result = spawnSync("sh", [path.join(root, "tools", "run-cli.sh"), binary, ...args],
    { cwd: scratch, encoding: "utf8", timeout: 10000, killSignal: "SIGKILL" });
  if (result.error) throw result.error;
  return result;
};
let checks = 0;
function assertReport(result, code, status) {
  assert.equal(result.status, code, result.stderr);
  const ownStream = code === 2 || code === 4 ? result.stderr : result.stdout;
  assert.equal(code === 2 || code === 4 ? result.stdout : result.stderr, "");
  assert.equal(ownStream.trim().split("\n").length, 1);
  const report = JSON.parse(ownStream);
  assert.equal(report.version, 4);
  assert.equal(report.status, status);
  checks++;
  return report;
}
function evaluate(spec, code, status) {
  fs.writeFileSync(inputPath, JSON.stringify(spec));
  return assertReport(run("repair-room-closure", inputPath), code, status);
}
function modified(fn) {
  const copy = structuredClone(sample);
  fn(copy);
  return copy;
}
function rejected(fn, pattern) {
  const result = evaluate(modified(fn), 2, "invalid");
  assert.match(result.reason, pattern);
  assert.ok(!("plan" in result) && !("retained" in result) && !("displaced" in result));
}
function workshop(spec) {
  return spec.timetable.find(booking => booking.id === "workshop");
}

const complete = evaluate(sample, 0, "complete");
assert.deepEqual(complete.displaced, ["workshop"]);
assert.deepEqual(complete.retained.map(booking => booking.request_id),
  ["briefing", "cleanup", "filming", "talk"]);
assert.deepEqual(complete.retained.find(booking => booking.request_id === "filming"),
  { request_id: "filming", room_id: "Cedar", start_minute: 625, stop_minute: 640, resources: ["camera"] });
assert.deepEqual(complete.plan, {
  placements: [{ request_id: "workshop", room_id: "Birch", start_minute: 640, stop_minute: 660, resources: ["camera"] }],
  unplaced: [], total_shift_minutes: 35,
});
assert.deepEqual(complete.omissions, []);
assert.deepEqual(evaluate(modified(s => { s.rooms.reverse(); s.timetable.reverse(); }), 0, "complete"), complete);

const unaffected = evaluate(modified(s => { s.closure.blocked = span(675, 700); }), 0, "complete");
assert.deepEqual(unaffected.displaced, []);
assert.equal(unaffected.retained.length, 5);
assert.deepEqual(unaffected.plan, { placements: [], unplaced: [], total_shift_minutes: 0 });

const partial = evaluate(modified(s => { workshop(s).window = span(605, 625); }), 3, "partial");
assert.deepEqual(partial.displaced, ["workshop"]);
assert.deepEqual(partial.plan.unplaced, ["workshop"]);
assert.deepEqual(partial.omissions, [{ request_id: "workshop", reason: "no-room-time" }]);

const exhausted = evaluate(modified(s => { s.state_limit = 1; }), 4, "uncertified");
assert.equal(exhausted.effort.visited, 1);
for (const key of ["plan", "retained", "displaced", "omissions"]) assert.equal(key in exhausted, false);

const reopen = evaluate(modified(s => {
  s.closure.blocked = span(610, 615);
  s.timetable = [workshop(s)];
  s.rooms = [s.rooms[0]];
  s.equipment_bookings = [];
}), 0, "complete");
assert.deepEqual(reopen.plan.placements,
  [{ request_id: "workshop", room_id: "Alder", start_minute: 615, stop_minute: 635, resources: ["camera"] }]);

const quoted = 'workshop "\\';
assert.deepEqual(evaluate(modified(s => { workshop(s).id = quoted; }), 0, "complete").displaced, [quoted]);
rejected(s => { s.version = 5; }, /unsupported room closure schedule version: 5/);
rejected(s => { s.state_limit = 0; }, /state_limit must be between/);
rejected(s => { delete s.closure; }, /\$\.closure is required/);
rejected(s => { s.closure.room_id = "Unknown"; }, /unknown closed room: Unknown/);
rejected(s => { s.closure.blocked = span(5, 5); }, /invalid closure interval/);
rejected(s => { s.timetable[0].slot.start = 579.5; }, /timetable\[0\]\.slot\.start/);
rejected(s => { s.timetable.push(workshop(s)); }, /invalid timetable:.*duplicate request ID/);
rejected(s => { s.timetable[0].slot.stop = 606; s.timetable[0].window.stop = 606; }, /invalid timetable:.*room overlap/);
rejected(s => { s.timetable.find(b => b.id === "filming").slot.start = 624;
  s.timetable.find(b => b.id === "filming").window.start = 624; }, /invalid timetable:.*equipment overlap/);
rejected(s => { workshop(s).resources.push("camera"); }, /duplicates an earlier resource ID/);
fs.writeFileSync(inputPath, "{");
assert.match(assertReport(run("repair-room-closure", inputPath), 2, "invalid").reason, /invalid JSON/);
assert.match(assertReport(run("repair-room-closure", path.join(scratch, "missing.json")), 2, "invalid").reason,
  /not a readable regular file/);
assert.match(assertReport(run("repair-room-closure", inputPath, inputPath), 2, "invalid").reason, /Usage/);
console.log(`Passed ${checks} room closure CLI checks`);
