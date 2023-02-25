/* Verify a saved outage repair without relying on the optimizer that made it. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const [root, scratch, binary] = process.argv.slice(2);
const timetablePath = path.join(scratch, "original.json");
const reportPath = path.join(scratch, "saved.json");
const fixture = JSON.parse(fs.readFileSync(path.join(root, "examples", "room-closure.json"), "utf8"));
let checks = 0;

function run(...args) {
  const result = spawnSync("sh", [path.join(root, "tools", "run-cli.sh"), binary, ...args],
    { cwd: scratch, encoding: "utf8", timeout: 10000, killSignal: "SIGKILL" });
  if (result.error) throw result.error;
  return result;
}

function repair(timetable, exit) {
  fs.writeFileSync(timetablePath, JSON.stringify(timetable));
  const result = run("repair-room-closure", timetablePath);
  assert.equal(result.status, exit, result.stderr);
  return JSON.parse(exit === 4 ? result.stderr : result.stdout);
}

function verify(timetable, report, expected) {
  fs.writeFileSync(timetablePath, JSON.stringify(timetable));
  fs.writeFileSync(reportPath, JSON.stringify(report));
  const result = run("verify-room-closure", timetablePath, reportPath);
  if (typeof expected === "string") {
    assert.equal(result.status, 0, result.stderr);
    assert.equal(result.stderr, "");
    assert.equal(result.stdout, expected + "\n");
  } else {
    assert.equal(result.status, 2, result.stderr);
    assert.equal(result.stdout, "");
    assert.match(result.stderr, expected);
  }
  checks++;
}

const complete = repair(fixture, 0);
const good = "Feasible: 1 rescheduled, 4 retained, total shift 35 minutes";
verify(fixture, complete, good);
const reordered = structuredClone(complete);
reordered.retained.reverse();
verify(fixture, reordered, good);

const tinyBudget = structuredClone(fixture);
tinyBudget.state_limit = 1;
verify(tinyBudget, complete, good);
verify(fixture, repair(tinyBudget, 4), /status must be complete or partial/);

const partialInput = structuredClone(fixture);
partialInput.timetable.find(b => b.id === "workshop").window.stop = 625;
const partial = repair(partialInput, 3);
verify(partialInput, partial, "Feasible: 0 rescheduled, 4 retained, total shift 0 minutes");

const noOverlap = structuredClone(fixture);
noOverlap.closure.blocked = {start: 675, stop: 700};
verify(noOverlap, repair(noOverlap, 0), "Feasible: 0 rescheduled, 5 retained, total shift 0 minutes");
verify(noOverlap, complete, /displaced IDs do not match/);

function tamper(change, expected) {
  const copy = structuredClone(complete);
  change(copy);
  verify(fixture, copy, expected);
}
tamper(p => { p.version = 3; }, /unsupported room closure report version: 3/);
tamper(p => { delete p.displaced; }, /displaced is required/);
tamper(p => { p.displaced = ["talk"]; }, /displaced IDs do not match/);
tamper(p => { p.displaced.push("workshop"); }, /displaced IDs do not match/);
tamper(p => { p.retained.pop(); }, /retained allocations do not match/);
tamper(p => { p.retained[1] = p.retained[0]; }, /retained allocations do not match/);
tamper(p => { p.retained[0].room_id = "Birch"; }, /retained allocations do not match/);
tamper(p => { p.retained[0].start_minute++; }, /retained allocations do not match/);
tamper(p => { p.retained.find(b => b.request_id === "filming").resources = []; }, /retained allocations do not match/);
tamper(p => { p.plan.placements[0].resources = []; }, /resource claims do not match/);
tamper(p => { p.plan.placements[0].start_minute = 615; p.plan.placements[0].stop_minute = 635;
  p.plan.total_shift_minutes = 10; }, /fixed equipment booking conflicts/);
tamper(p => { p.plan.placements[0].room_id = "Unknown"; }, /unknown room/);
tamper(p => { p.plan.placements[0].stop_minute--; }, /wrong duration/);
tamper(p => { p.plan.placements[0].start_minute = 665; p.plan.placements[0].stop_minute = 685;
  p.plan.total_shift_minutes = 60; }, "Feasible: 1 rescheduled, 4 retained, total shift 60 minutes");
tamper(p => { p.plan.total_shift_minutes = 0; }, /reported shift does not match/);
tamper(p => { p.plan.unplaced = ["workshop"]; }, /status does not match/);
tamper(p => { p.status = "partial"; }, /status does not match/);
tamper(p => { p.effort = {visited: 0, pruned: 0}; p.omissions = [{ reason: "not a proof" }]; }, good);

const invalid = structuredClone(fixture);
invalid.timetable.push(invalid.timetable[0]);
verify(invalid, complete, /invalid timetable:.*duplicate request ID/);

for (const args of [[timetablePath], [timetablePath, reportPath, "extra"],
  [timetablePath, path.join(scratch, "missing.json")]]) {
  const result = run("verify-room-closure", ...args);
  assert.equal(result.status, 2, result.stderr);
  assert.equal(result.stdout, "");
  assert.match(result.stderr, /Usage|not a readable regular file/);
  checks++;
}
console.log(`Passed ${checks} saved room closure CLI checks`);
