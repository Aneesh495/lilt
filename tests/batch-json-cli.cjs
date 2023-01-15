/* Verify the wire contract from an unrelated working directory. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const [root, work] = process.argv.slice(2);
const program = path.join(work, "lilt.jarr");
const wrapper = path.join(root, "tools", "run-cli.sh");
const large = JSON.parse(fs.readFileSync(path.join(root, "examples", "large-joint-repair.json"), "utf8"));
const write = (name, data) => fs.writeFileSync(path.join(work, name), JSON.stringify(data));
let checks = 0;

function invoke(...args) {
  const response = spawnSync("sh", [wrapper, program, ...args], {
    cwd: work, encoding: "utf8", timeout: 10000, killSignal: "SIGKILL",
  });
  if (response.error) throw response.error;
  return response;
}

function report(name, code) {
  const { stdout, stderr, status } = invoke("plan-batch-pruned", "--json", name);
  assert.equal(status, code, name + ": " + stderr);
  const failed = code === 2 || code === 4;
  assert.equal(failed ? stdout : stderr, "", name);
  const line = failed ? stderr : stdout;
  assert.match(line, /^[^\n\r]+\n$/, name);
  checks++;
  return JSON.parse(line);
}

const ids = "ABCDEFGH".split("");
const effort = (visited, pruned) => ({ visited, pruned });
const envelope = (status, fields) => ({ version: 1, status, ...fields });
const placement = (request_id, room_id) => ({ request_id, room_id, start_minute: 0, stop_minute: 1 });
const plan = (placements, unplaced) => ({ placements, unplaced, total_shift_minutes: 0 });

write("large schedule.json", large);
const expected = envelope("complete", {
  effort: effort(45, 36), plan: plan(ids.map(id => placement(id, id)), []),
});
assert.deepEqual(report("large schedule.json", 0), expected);
write("reordered.json", { ...large, rooms: [...large.rooms].reverse(), requests: [...large.requests].reverse() });
assert.deepEqual(report("reordered.json", 0), expected);
write("exhausted.json", { ...large, state_limit: 44 });
assert.deepEqual(report("exhausted.json", 4), envelope("uncertified", {
  effort: effort(44, 35), reason: "state limit exceeded; no optimal plan is certified",
}));

const availableRoom = large.rooms[0];
const [first, second] = large.requests.slice(-2).reverse();
write("partial.json", { ...large, rooms: [availableRoom], requests: [second, first] });
const one = report("partial.json", 3);
assert.equal(one.status, "partial");
assert.deepEqual(one.plan, plan([placement(first.id, availableRoom.id)], [second.id]));
assert.ok(one.effort.visited > one.effort.pruned);

write("empty.json", { ...large, requests: [], rooms: [], state_limit: 1 });
assert.deepEqual(report("empty.json", 0), envelope("complete", {
  effort: effort(1, 0), plan: plan([], []),
}));

write("no-room.json", { ...large, requests: [first], rooms: [] });
assert.deepEqual(report("no-room.json", 3), envelope("partial", {
  effort: effort(2, 0), plan: plan([], [first.id]),
}));

const specialRequest = 'quote" slash\\ tab\t newline\n low\u0001 NUL\u0000 café 你好';
const specialRoom = 'room"\\\r\u001f 💡';
write("escaped.json", { ...large, rooms: [{ ...availableRoom, id: specialRoom }],
  requests: [{ ...first, id: specialRequest }] });
assert.deepEqual(report("escaped.json", 0), envelope("complete", {
  effort: effort(3, 1), plan: plan([placement(specialRequest, specialRoom)], []),
}));

write("duplicate.json", { ...large, requests: [{ ...first, id: specialRequest }, { ...first, id: specialRequest }] });
assert.deepEqual(report("duplicate.json", 2), envelope("invalid", {
  reason: "invalid schedule: duplicate request ID: " + specialRequest,
}));
write("bad-limit.json", { ...large, state_limit: 0 });
assert.deepEqual(report("bad-limit.json", 2), envelope("invalid", {
  reason: "invalid schedule: state limit must be between 1 and 100000",
}));
fs.writeFileSync(path.join(work, "broken.json"), "{");
assert.deepEqual(report("broken.json", 2), envelope("invalid", { reason: "invalid JSON" }));
assert.deepEqual(report("missing file.json", 2), envelope("invalid", {
  reason: "not a readable regular file: missing file.json",
}));
fs.mkdirSync(path.join(work, "directory.json"));
assert.deepEqual(report("directory.json", 2), envelope("invalid", {
  reason: "not a readable regular file: directory.json",
}));

write("reference.json", { ...large, version: 2, search_limit: 100 });
assert.deepEqual(report("reference.json", 2), envelope("invalid", {
  reason: "unsupported pruned batch schedule version: 2",
}));

const misuse = invoke("plan-batch-pruned", "--json");
assert.equal(misuse.status, 2);
assert.equal(misuse.stdout, "");
assert.match(misuse.stderr, /^lilt: Usage:/);
checks++;

const old = invoke("plan-batch-pruned", "large schedule.json");
assert.equal(old.status, 0);
assert.equal(old.stderr, "");
assert.equal(old.stdout, ids.map(id => `Assigned "${id}": "${id}" [0, 1)\n`).join("") + "Total shift: 0 minutes\n");
checks++;
const legacyExhausted = invoke("plan-batch-pruned", "exhausted.json");
assert.equal(legacyExhausted.status, 4);
assert.equal(legacyExhausted.stdout, "");
assert.equal(legacyExhausted.stderr, "lilt: state limit exceeded; no optimal plan is certified\n");
checks++;
console.log(`Lilt JSON batch CLI: ${checks} scenarios verified.`);
