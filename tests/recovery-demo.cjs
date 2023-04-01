"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const root = path.resolve(__dirname, "..");
const program = path.resolve(process.argv[2]);
const demo = path.join(root, "tools/demo-room-recovery.cjs");
const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "lilt-demo-check-"));
try {
  const run = (binary, output) => spawnSync(process.execPath, [demo, binary, output],
    {cwd: scratch, encoding: "utf8", timeout: 90_000});
  const files = ["01-incident.json", "02-first-report.json", "03-first-snapshot.json",
    "04-retry-incident.json", "05-retry-report.json", "06-final-snapshot.json"];
  const fixtureNames = ["room-closures.json", "retry-incident.json"];
  const readFixtures = () => fixtureNames.map(name =>
    fs.readFileSync(path.join(root, "examples", name), "utf8"));
  const before = readFixtures();
  const out = path.join(scratch, "repair artifacts");
  const success = run(program, out);
  assert.ifError(success.error);
  assert.equal(success.status, 0, success.stderr);
  assert.equal(success.stderr, "");
  assert.match(success.stdout, /talk.*Alder.*10:05/);
  assert.match(success.stdout, /Still deferred: second-talk/);
  assert.deepEqual(fs.readdirSync(out).sort(), files);
  const data = name => JSON.parse(fs.readFileSync(path.join(out, name), "utf8"));
  const first = data("03-first-snapshot.json");
  const final = data("06-final-snapshot.json");
  assert.equal(data("02-first-report.json").status, "partial");
  assert.equal(data("05-retry-report.json").status, "complete");
  assert.deepEqual(first.unplaced.map(row => row.id).sort(), ["second-talk", "talk"]);
  assert.deepEqual(final.unplaced, first.unplaced.filter(row => row.id === "second-talk"));
  const inRoom = id => final.timetable.find(row => row.id === id);
  assert.deepEqual(inRoom("talk").slot, {start: 605, stop: 615});
  assert.equal(inRoom("talk").room_id, "Alder");
  assert.equal(inRoom("workshop").room_id, "Birch");
  assert.deepEqual(inRoom("workshop").resources, ["camera"]);
  for (const id of ["briefing", "cleanup", "filming"]) {
    assert.deepEqual(inRoom(id), first.timetable.find(row => row.id === id));
  }
  assert.deepEqual(readFixtures(), before);

  const guarded = path.join(out, files[0]);
  const sentinel = fs.readFileSync(guarded);
  const repeat = run(program, out);
  assert.ifError(repeat.error);
  assert.equal(repeat.status, 1);
  assert.match(repeat.stderr, /already exists/);
  assert.deepEqual(fs.readFileSync(guarded), sentinel);

  const dangling = path.join(scratch, "dangling-output");
  const destination = path.join(scratch, "not-created");
  fs.symlinkSync(destination, dangling);
  const symbolic = run(program, dangling);
  assert.ifError(symbolic.error);
  assert.equal(symbolic.status, 1);
  assert.match(symbolic.stderr, /already exists/);
  assert.equal(fs.readlinkSync(dangling), destination);
  assert.equal(fs.existsSync(destination), false);

  const badProgram = path.join(scratch, "failing.jarr");
  fs.writeFileSync(badProgram, 'console.error("simulated exhausted planner"); process.exit(4);\n');
  const unavailable = path.join(scratch, "failed recovery");
  const failure = run(badProgram, unavailable);
  assert.ifError(failure.error);
  assert.equal(failure.status, 1);
  assert.match(failure.stderr, /expected exit 3, got 4.*simulated exhausted planner/);
  assert.equal(failure.stdout, "");
  assert.equal(fs.existsSync(unavailable), false);

  const emptyPartial = path.join(scratch, "empty-partial.jarr");
  fs.writeFileSync(emptyPartial, "process.exit(3);\n");
  const malformed = run(emptyPartial, unavailable);
  assert.ifError(malformed.error);
  assert.equal(malformed.status, 1);
  assert.match(malformed.stderr, /did not return a JSON object/);
  assert.equal(fs.existsSync(unavailable), false);

  console.log("Recovery demo: two incidents, preserved backlog, output guard, and two failure paths passed.");
} finally {
  fs.rmSync(scratch, {recursive: true, force: true});
}
