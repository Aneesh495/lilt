/* Generate authentic reports, then verify them with the saved-report CLI. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const [root, scratch, binary] = process.argv.slice(2);
const schedulePath = path.join(scratch, "schedule.json");
const reportPath = path.join(scratch, "report.json");
const span = (start, stop) => ({ start, stop });
const job = (id, equipment, resources) => ({
  id, resources, meeting: { window: span(0, 4), duration: 2, preferred: 0, attendees: 4, equipment },
});
const schedule = {
  version: 5, state_limit: 1000, equipment_bookings: [{ resource_id: "kit", blocked: span(3, 4) }],
  rooms: [{ id: "A", seats: 8, equipment: ["screen"], blocked: [] },
    { id: "B", seats: 8, equipment: ["lab"], blocked: [] }],
  requests: [job('a"\\', ["screen"], ["kit"]), job("b", ["lab"], ["kit", "camera"])],
};
function run(...args) {
  const proc = spawnSync("sh", [path.join(root, "tools/run-cli.sh"), binary, ...args],
    { cwd: scratch, encoding: "utf8", timeout: 10000, killSignal: "SIGKILL" });
  if (proc.error) throw proc.error;
  return proc;
}
function write(file, object) { fs.writeFileSync(file, JSON.stringify(object)); }
function generate(spec, flag, code) {
  write(schedulePath, spec);
  const p = run("plan-batch-equipment", flag, schedulePath);
  assert.equal(p.status, code, p.stderr);
  return JSON.parse(code === 4 ? p.stderr : p.stdout);
}
let checks = 0;
function verify(report, code, pattern) {
  write(reportPath, report);
  const p = run("verify-batch-equipment", schedulePath, reportPath);
  assert.equal(p.status, code, p.stderr);
  assert.equal(code === 0 ? p.stderr : p.stdout, "");
  assert.match(code === 0 ? p.stdout : p.stderr, pattern);
  checks++;
}
function changed(report, fn) { const c = structuredClone(report); fn(c); return c; }
const partial = generate(schedule, "--json", 3);
verify(partial, 0, /Feasible: 1 placed, total shift 0 minutes/);
verify(generate(schedule, "--explain-json", 3), 0, /Feasible: 1 placed/);
const withoutBookings = { ...schedule, version: 4 };
delete withoutBookings.equipment_bookings;
verify(generate(withoutBookings, "--explain-json", 0), 0, /Feasible: 2 placed, total shift 2 minutes/);
write(schedulePath, schedule);
verify(changed(partial, r => { r.status = "complete"; }), 2, /status does not match/);
verify(changed(partial, r => { r.version = 1; }), 2, /unsupported equipment report version/);
verify(changed(partial, r => { r.plan.placements[0].resources = []; }), 2, /resource claims do not match/);
verify(changed(partial, r => { r.plan.placements[0].resources = ["kit", "kit"]; }), 2, /resource claims do not match/);
verify(changed(partial, r => { r.plan.total_shift_minutes = 1; }), 2, /reported shift does not match/);
verify(changed(partial, r => { r.plan.unplaced[0] = "ghost"; }), 2, /unknown request/);
verify(changed(partial, r => { r.plan.placements[0].start_minute = 0.5; }), 2, /start_minute must be a bounded whole number/);
verify(changed(partial, r => {
  r.plan.placements[0].start_minute = 2;
  r.plan.placements[0].stop_minute = 4;
  r.plan.total_shift_minutes = 2;
}), 2, /fixed equipment booking conflicts/);
const overlap = generate(withoutBookings, "--json", 0);
verify(changed(overlap, r => {
  r.plan.placements.find(item => item.request_id === "b").resources.reverse();
}), 0, /Feasible: 2 placed/);
// The same partial plan is feasible against a schedule that admits a better plan.
verify(partial, 0, /Feasible: 1 placed/);
verify(changed(overlap, r => {
  for (const item of r.plan.placements) { item.start_minute = 0; item.stop_minute = 2; }
  r.plan.total_shift_minutes = 0;
}), 2, /equipment overlap/);
verify(generate({ ...schedule, state_limit: 1 }, "--json", 4), 2, /status must be complete or partial/);
verify({ version: 2, status: "invalid", reason: "bad" }, 2, /status must be complete or partial/);
write(schedulePath, schedule);
fs.writeFileSync(reportPath, "{");
const malformed = run("verify-batch-equipment", schedulePath, reportPath);
assert.equal(malformed.status, 2);
assert.equal(malformed.stdout, "");
assert.match(malformed.stderr, /invalid JSON/);
checks++;
const missing = run("verify-batch-equipment", schedulePath, path.join(scratch, "missing.json"));
assert.equal(missing.status, 2);
assert.match(missing.stderr, /not a readable regular file/);
checks++;
console.log(`Passed ${checks} saved equipment report CLI checks`);
