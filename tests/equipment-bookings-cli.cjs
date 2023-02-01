/* Verify fixed equipment bookings through the real versioned CLI. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const [root, scratch, program = path.join(scratch, "lilt.jarr")] = process.argv.slice(2);
const fixture = path.join(scratch, "equipment-bookings.json");
const room = { id: "Studio", seats: 12, equipment: [], blocked: [] };
const request = {
  id: "film", resources: ["camera"], meeting: {
    window: { start: 0, stop: 4 }, duration: 2, preferred: 0, attendees: 2, equipment: [],
  },
};
const booking = (resource_id, start, stop) => ({ resource_id, blocked: { start, stop } });
const base = { version: 5, rooms: [room], requests: [request], state_limit: 100,
  equipment_bookings: [] };
let count = 0;

function run(input, expectedCode) {
  fs.writeFileSync(fixture, JSON.stringify(input));
  const result = spawnSync("sh", [path.join(root, "tools", "run-cli.sh"), program,
    "plan-batch-equipment", "--json", path.basename(fixture)], {
    cwd: scratch, encoding: "utf8", timeout: 10000, killSignal: "SIGKILL",
  });
  if (result.error) throw result.error;
  assert.equal(result.status, expectedCode, result.stderr);
  const error = expectedCode === 2 || expectedCode === 4;
  assert.equal(error ? result.stdout : result.stderr, "");
  const reply = JSON.parse(error ? result.stderr : result.stdout);
  assert.equal(reply.version, 2);
  count++;
  return reply;
}

const late = run({ ...base, equipment_bookings: [booking("camera", 0, 2)] }, 0);
assert.equal(late.status, "complete");
assert.deepEqual(late.plan, { placements: [{ request_id: "film", room_id: "Studio",
  start_minute: 2, stop_minute: 4, resources: ["camera"] }], unplaced: [], total_shift_minutes: 2 });
const legacy = run({ ...base, version: 4, equipment_bookings: undefined }, 0);
assert.deepEqual(run(base, 0), legacy);
assert.deepEqual(run({ ...base, equipment_bookings: [
  booking("other kit", 0, 4), booking("camera", 2, 4),
] }, 0).plan, legacy.plan);
const blocks = [booking("camera", 0, 2), booking("camera", 1, 4)];
const partial = run({ ...base, equipment_bookings: blocks }, 3);
assert.equal(partial.status, "partial");
assert.deepEqual(partial.plan, { placements: [], unplaced: ["film"], total_shift_minutes: 0 });
assert.deepEqual(run({ ...base, equipment_bookings: blocks.slice().reverse() }, 3), partial);
const capped = run({ ...base, equipment_bookings: [booking("camera", 0, 2)], state_limit: 1 }, 4);
assert.equal(capped.status, "uncertified");
assert.ok(!("plan" in capped));

for (const [value, pattern] of [
  [undefined, /\$\.equipment_bookings is required/],
  [null, /\$\.equipment_bookings must be an array/],
  [[23], /\$\.equipment_bookings\[0\] must be an object/],
  [[{ blocked: { start: 0, stop: 2 } }], /\$\.equipment_bookings\[0\]\.resource_id is required/],
  [[booking("", 0, 2)], /\$\.equipment_bookings\[0\]\.resource_id must not be empty/],
  [[{ resource_id: "camera" }], /\$\.equipment_bookings\[0\]\.blocked is required/],
  [[booking("camera", 0, 1.5)], /\$\.equipment_bookings\[0\]\.blocked\.stop must be a bounded whole number/],
  [[booking("camera", 2, 2)], /\$\.equipment_bookings\[0\]\.blocked must have start < stop/],
  [[booking("camera", 3, 2)], /\$\.equipment_bookings\[0\]\.blocked must have start < stop/],
  [Array.from({ length: 65 }, () => booking("camera", 0, 2)), /\$\.equipment_bookings allows at most 64 bookings/],
]) {
  const result = run({ ...base, equipment_bookings: value }, 2);
  assert.equal(result.status, "invalid");
  assert.ok(!("plan" in result));
  assert.match(result.reason, pattern);
}
assert.equal(run({ ...base, requests: [],
  equipment_bookings: Array.from({ length: 64 }, () => booking("camera", 0, 2)),
}, 0).status, "complete");
const example = JSON.parse(fs.readFileSync(
  path.join(root, "examples", "booked-equipment-repair.json"), "utf8"));
assert.deepEqual(run(example, 3).plan, {
  placements: [{ request_id: "workshop", room_id: "Birch", start_minute: 30,
    stop_minute: 60, resources: ["camera-kit"] }],
  unplaced: ["film"], total_shift_minutes: 30,
});
console.log(`Lilt fixed equipment booking CLI: ${count} scenarios verified.`);
