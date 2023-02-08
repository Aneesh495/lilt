/* Exercise both equipment report versions through the installed CLI entry point. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const [root, scratch, program = path.join(scratch, "lilt.jarr"), baseline] = process.argv.slice(2);
const fixture = path.join(scratch, "explain-equipment.json");
const span = (start, stop) => ({ start, stop });
const room = (id, feature) => ({ id, seats: 8, equipment: [feature], blocked: [] });
const job = (id, feature, start, kit) => ({
  id, resources: kit ? [kit] : [], meeting: {
    window: span(start, start + 1), duration: 1, preferred: start,
    attendees: 4, equipment: [feature],
  },
});
const base = {
  version: 5, rooms: [room("Alder", "screen"), room("Birch", "lab")],
  requests: [
    job("D", "whiteboard", 0), job("C", "lab", 1, "camera"),
    job('B"\\', "lab", 0, "tripod"), job("A", "screen", 0, "tripod"),
    job("E", "lab", 2, "camera"),
  ],
  equipment_bookings: [{ resource_id: "camera", blocked: span(1, 2) }],
  state_limit: 100,
};
let count = 0;

function run(flag, expectedCode, argv = [path.basename(fixture)], binary = program) {
  const proc = spawnSync("sh", [path.join(root, "tools", "run-cli.sh"), binary,
    "plan-batch-equipment", flag, ...argv], {
    cwd: scratch, encoding: "utf8", timeout: 10000, killSignal: "SIGKILL",
  });
  if (proc.error) throw proc.error;
  assert.equal(proc.status, expectedCode, proc.stderr);
  const error = expectedCode === 2 || expectedCode === 4;
  assert.equal(error ? proc.stdout : proc.stderr, "");
  const body = error ? proc.stderr : proc.stdout;
  assert.deepEqual(body.split("\n"), [body.trimEnd(), ""]);
  count++;
  return { bytes: body, reply: JSON.parse(body) };
}

function compare(schedule, code, expected, argv) {
  fs.writeFileSync(fixture, JSON.stringify(schedule));
  const { reply: reviewed } = run("--explain-json", code, argv);
  const { bytes, reply: current } = run("--json", code, argv);
  if (baseline) assert.equal(bytes, run("--json", code, argv, baseline).bytes);
  assert.equal(reviewed.version, 3);
  assert.equal(current.version, 2);
  assert.ok(!("omissions" in current));
  assert.equal(Object.hasOwn(reviewed, "omissions"), expected !== undefined);
  assert.deepEqual(reviewed.omissions, expected);
  const { omissions, ...report } = reviewed;
  assert.deepEqual({ ...report, version: 2 }, current);
  return reviewed;
}

const expected = [
  { request_id: 'B"\\', reason: "not-selected" },
  { request_id: "C", reason: "fixed-equipment-booking" },
  { request_id: "D", reason: "no-room-time" },
];
const partial = compare(base, 3, expected);
assert.equal(partial.status, "partial");
assert.deepEqual(partial.plan.unplaced, expected.map(x => x.request_id));
assert.deepEqual(compare({ ...base, requests: base.requests.slice().reverse(),
  rooms: base.rooms.slice().reverse() }, 3, expected), partial);
assert.equal(compare({ ...base, requests: base.requests.slice(-1) }, 0, []).status, "complete");
assert.equal(compare({ ...base, requests: [], version: 4 }, 0, []).status, "complete");
const exhausted = compare({ ...base, state_limit: 1 }, 4, undefined);
assert.equal(exhausted.status, "uncertified");
assert.ok(!("plan" in exhausted));
const invalid = compare({ ...base, equipment_bookings: null }, 2, undefined);
assert.match(invalid.reason, /equipment_bookings must be an array/);
assert.ok(!("plan" in invalid));
const duplicate = compare({ ...base, requests: [base.requests[0], base.requests[0]] }, 2, undefined);
assert.match(duplicate.reason, /duplicate request ID/);
assert.ok(!("plan" in duplicate));
const missing = compare(base, 2, undefined, ["absent.json"]);
assert.match(missing.reason, /not a readable regular file/);
console.log(`Lilt equipment explanation CLI: ${count} invocations verified.`);
