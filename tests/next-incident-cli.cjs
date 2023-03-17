/* Use two actual incident cycles, not a hand-built imitation of a snapshot. */
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const [root, scratch, binary] = process.argv.slice(2);
const fixture = JSON.parse(fs.readFileSync(path.join(root, "examples", "room-closures.json"), "utf8"));
const write = (name, value) => {
  const file = path.join(scratch, name);
  fs.writeFileSync(file, JSON.stringify(value));
  return file;
};
let checks = 0;

function run(...args) {
  const result = spawnSync("sh", [path.join(root, "tools", "run-cli.sh"), binary, ...args],
    { cwd: scratch, encoding: "utf8", timeout: 10000, killSignal: "SIGKILL" });
  if (result.error) throw result.error;
  return result;
}

function success(exit, ...args) {
  const result = run(...args);
  assert.equal(result.status, exit, result.stderr);
  assert.equal(result.stderr, "");
  checks++;
  return result.stdout;
}

const original = write("first.json", fixture);
const firstReport = write("first-repair.json", JSON.parse(success(3, "repair-room-closures", original)));
const snapshot = JSON.parse(success(3, "apply-room-closures", original, firstReport));
const template = JSON.parse(fs.readFileSync(path.join(root, "examples", "next-incident.json"), "utf8"));
assert.deepEqual(template.rooms, fixture.rooms);
assert.deepEqual(template.equipment_bookings, fixture.equipment_bookings);

function prepare(next, saved) {
  const spec = write("next-spec.json", next);
  const checkpoint = write("snapshot.json", saved);
  const output = success(0, "prepare-next-incident", spec, checkpoint);
  assert.equal(fs.readFileSync(spec, "utf8"), JSON.stringify(next));
  assert.equal(fs.readFileSync(checkpoint, "utf8"), JSON.stringify(saved));
  return output;
}

const normalized = JSON.parse(prepare(template, snapshot));
assert.deepEqual(normalized, {...template, timetable: snapshot.timetable});
assert(!normalized.timetable.some(row => row.id === "talk"));
assert(!Object.hasOwn(normalized, "unplaced"));
const second = write("second.json", normalized);
const result = JSON.parse(success(0, "repair-room-closures", second));
assert.deepEqual(result.displaced, ["workshop"]);
assert.deepEqual(result.plan.placements, [{
  request_id: "workshop", room_id: "Alder", start_minute: 605, stop_minute: 625, resources: ["camera"]
}]);
assert.equal(result.plan.total_shift_minutes, 35);
const secondReport = write("second-repair.json", result);
assert.match(success(0, "verify-room-closures", second, secondReport), /1 rescheduled, 3 retained/);
const secondSnapshot = JSON.parse(success(0, "apply-room-closures", second, secondReport));
assert.deepEqual(secondSnapshot.timetable.find(row => row.id === "workshop").slot, {start: 605, stop: 625});
assert.deepEqual(secondSnapshot.unplaced, []);

const empty = {...snapshot, status: "complete", timetable: [], unplaced: [], total_shift_minutes: 0};
assert.deepEqual(JSON.parse(prepare(template, empty)).timetable, []);

function rejected(spec, saved, diagnostic) {
  const result = run("prepare-next-incident", write("invalid-spec.json", spec), write("invalid-snapshot.json", saved));
  assert.equal(result.status, 2, result.stderr);
  assert.equal(result.stdout, "");
  assert.match(result.stderr, diagnostic);
  checks++;
}

rejected({...template, timetable: []}, snapshot, /must omit timetable/);
rejected({...template, version: 6}, snapshot, /unsupported multi-room closure schedule version/);
rejected({...template, closures: []}, snapshot, /must contain at least one/);
rejected({...template, closures: [{room_id: "Unknown", blocked: {start: 1, stop: 5}}]}, snapshot, /unknown closed room/i);
rejected(template, {...snapshot, version: 2}, /expected a version 1 Lilt timetable snapshot/);
rejected(template, {...snapshot, status: "uncertified"}, /status must be complete or partial/);
rejected(template, {...snapshot, status: "complete"}, /status does not match/);
rejected(template, {...snapshot, unplaced: [snapshot.timetable[0]]}, /duplicate booking IDs/);
rejected(template, {...snapshot, unplaced: [null]}, /snapshot.unplaced/);
rejected(template, {...snapshot, timetable: [snapshot.timetable[0], snapshot.timetable[0]]}, /duplicate booking IDs/);
rejected({...template, equipment_bookings: [{resource_id: "camera", blocked: {start: 650, stop: 655}}]},
  snapshot, /equipment booking conflicts/);
const readError = run("prepare-next-incident", write("next-valid.json", template), path.join(scratch, "missing.json"));
assert.equal(readError.status, 2);
assert.equal(readError.stdout, "");
assert.match(readError.stderr, /not a readable regular file/);
checks++;
console.log(`Passed ${checks} next incident CLI checks`);
