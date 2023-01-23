/* Exercise the v4 equipment wire contract from a separate working directory. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const [root, scratch] = process.argv.slice(2);
const program = path.join(scratch, "lilt.jarr");
const wrapper = path.join(root, "tools", "run-cli.sh");
const rooms = [
  { id: "Alpha", seats: 12, equipment: ["screen"], blocked: [] },
  { id: "Beta", seats: 12, equipment: ["lab"], blocked: [] },
];
const camera = 'camera "A" ☃';
const job = (id, equipment, resources, stop = 1) => ({
  id, resources,
  meeting: { window: { start: 0, stop }, duration: 1, preferred: 0,
    attendees: 4, equipment: [equipment] },
});
const a = job("A", "screen", [camera, "adapter"]);
const b = job("B", "lab", [camera]);
const input = { version: 4, rooms, requests: [a, b], state_limit: 100 };
let count = 0;

function run(data, code, source = "fixture.json") {
  if (data !== null) fs.writeFileSync(path.join(scratch, source), JSON.stringify(data));
  const res = spawnSync("sh", [wrapper, program, "plan-batch-equipment", "--json", source], {
    cwd: scratch, encoding: "utf8", timeout: 10000, killSignal: "SIGKILL",
  });
  if (res.error) throw res.error;
  assert.equal(res.status, code, res.stderr);
  assert.equal(code === 2 || code === 4 ? res.stdout : res.stderr, "");
  const reply = JSON.parse(code === 2 || code === 4 ? res.stderr : res.stdout);
  assert.equal(reply.version, 2);
  count++;
  return reply;
}
const placement = (request_id, room_id, start_minute, resources) => ({
  request_id, room_id, start_minute, stop_minute: start_minute + 1, resources,
});
const first = placement("A", "Alpha", 0, ["adapter", camera]);
const partial = run(input, 3);
assert.equal(partial.status, "partial");
assert.deepEqual(partial.plan, { placements: [first], unplaced: ["B"], total_shift_minutes: 0 });
assert.ok(partial.effort.visited > 1);

const flexible = job("B", "lab", [camera], 2);
const complete = run({ ...input, requests: [a, flexible] }, 0);
assert.equal(complete.status, "complete");
assert.deepEqual(complete.plan, { placements: [first, placement("B", "Beta", 1, [camera])],
  unplaced: [], total_shift_minutes: 1 });
assert.deepEqual(run({ ...input, rooms: rooms.slice().reverse(),
  requests: [flexible, { ...a, resources: a.resources.slice().reverse() }] }, 0), complete);

const disjoint = run({ ...input, requests: [a, { ...b, resources: [] }] }, 0);
assert.deepEqual(disjoint.plan.placements, [first, placement("B", "Beta", 0, [])]);
const exhausted = run({ ...input, state_limit: 1 }, 4);
assert.equal(exhausted.status, "uncertified");
assert.deepEqual(exhausted.effort, { visited: 1, pruned: 0 });
assert.ok(!("plan" in exhausted));

for (const [resources, expected] of [
  [undefined, /\$\.requests\[1\]\.resources is required/],
  [camera, /\$\.requests\[1\]\.resources must be an array/],
  [[13], /\$\.requests\[1\]\.resources\[0\] must be a string/],
  [[""], /\$\.requests\[1\]\.resources\[0\] must not be empty/],
  [[camera, camera], /\$\.requests\[1\]\.resources\[1\] duplicates an earlier resource ID/],
  [Array.from({ length: 9 }, (_, i) => String(i)), /\$\.requests\[1\]\.resources allows at most 8 claims/],
]) {
  const rejected = run({ ...input, requests: [a, { ...b, resources }] }, 2);
  assert.equal(rejected.status, "invalid");
  assert.match(rejected.reason, expected);
}
assert.match(run({ ...input, version: 3 }, 2).reason, /unsupported equipment batch schedule version: 3/);
assert.match(run(null, 2, "missing.json").reason, /not a readable regular file/);
assert.equal(run({ ...input, rooms: [], requests: [] }, 0).status, "complete");
const demo = JSON.parse(fs.readFileSync(
  path.join(root, "examples", "shared-equipment-repair.json"), "utf8"));
const demoResult = run(demo, 0);
assert.deepEqual(demoResult.plan.placements, [
  { ...placement("film", "Alder", 0, ["camera-kit"]), stop_minute: 30 },
  { ...placement("workshop", "Birch", 30, ["camera-kit"]), stop_minute: 60 },
]);
assert.equal(demoResult.plan.total_shift_minutes, 30);
const old = spawnSync("sh", [wrapper, program, "plan-batch-pruned", "--json", "fixture.json"], {
  cwd: scratch, encoding: "utf8", timeout: 10000, killSignal: "SIGKILL",
});
if (old.error) throw old.error;
assert.equal(old.status, 2);
assert.equal(old.stdout, "");
assert.deepEqual(JSON.parse(old.stderr), {
  version: 1, status: "invalid", reason: "unsupported pruned batch schedule version: 4",
});
count++;
console.log(`Lilt equipment batch CLI: ${count} scenarios verified.`);
