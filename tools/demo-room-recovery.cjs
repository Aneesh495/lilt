"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");

const root = path.resolve(__dirname, "..");
const runner = path.join(root, "tools", "run-cli.sh");

function readFixture(name) {
  return JSON.parse(fs.readFileSync(path.join(root, "examples", name), "utf8"));
}

function runStep(binary, scratch, expected, command, ...inputs) {
  const run = spawnSync("sh", [runner, binary, command, ...inputs], {
    cwd: scratch, encoding: "utf8", timeout: 15_000,
  });
  if (run.error) throw run.error;
  if (run.status !== expected || run.stderr) {
    const detail = run.stderr.trim();
    throw new Error(`${command}: expected exit ${expected}, got ${run.status ?? run.signal}${detail ? ": " + detail : ""}`);
  }
  return run.stdout;
}

function readObject(command, stdout) {
  let result;
  try {
    result = JSON.parse(stdout);
  } catch {
    // Treat an empty or non-JSON partial response like a planner failure.
  }
  if (!result || typeof result !== "object" || Array.isArray(result)) {
    throw new Error(`${command} did not return a JSON object`);
  }
  return result;
}

function time(minute) {
  return [Math.floor(minute / 60), minute % 60].map(x => String(x).padStart(2, "0")).join(":");
}

function demo(binary, out) {
  try {
    fs.lstatSync(out);
    throw new Error(`output already exists: ${out}`);
  } catch (error) {
    if (error.code !== "ENOENT") throw error;
  }
  const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "lilt-recovery-"));
  try {
    const names = [];
    function save(name, text) {
      fs.writeFileSync(path.join(scratch, name), text, {flag: "wx"});
      names.push(name);
      return name;
    }
    function model(name, value) {
      return save(name, JSON.stringify(value, null, 2) + "\n");
    }
    function capture(name, expected, command, ...args) {
      const stdout = runStep(binary, scratch, expected, command, ...args);
      const parsed = readObject(command, stdout);
      return {name: save(name, stdout), value: parsed};
    }

    // Use an actual booking for the other deferred meeting, not a synthetic edit
    // to the intermediate snapshot. The meetings touch but do not overlap.
    const first = readFixture("room-closures.json");
    const talk = first.timetable.find(row => row.id === "talk");
    const secondSlot = {start: 615, stop: 620};
    first.timetable.push({...talk, id: "second-talk", slot: secondSlot, window: secondSlot});
    first.closures.push({room_id: "Birch", blocked: secondSlot});
    const firstPath = model("01-incident.json", first);
    const firstReport = capture("02-first-report.json", 3, "repair-room-closures", firstPath);
    runStep(binary, scratch, 0, "verify-room-closures", firstPath, firstReport.name);
    const firstSnapshot = capture("03-first-snapshot.json", 3, "apply-room-closures", firstPath, firstReport.name);

    const retryPath = model("04-retry-incident.json", readFixture("retry-incident.json"));
    const retryReport = capture("05-retry-report.json", 0, "repair-room-closures-with-retries", retryPath, firstSnapshot.name);
    runStep(binary, scratch, 0, "verify-room-closures-with-retries", retryPath, firstSnapshot.name, retryReport.name);
    const final = capture("06-final-snapshot.json", 3, "apply-room-closures-with-retries",
      retryPath, firstSnapshot.name, retryReport.name).value;
    assert.equal(firstReport.value.status, "partial");
    assert.equal(retryReport.value.status, "complete");
    assert.deepEqual(firstSnapshot.value.unplaced.map(row => row.id).sort(), ["second-talk", "talk"]);
    const restored = final.timetable.find(row => row.id === "talk");
    assert.equal(restored?.room_id, "Alder");
    assert.equal(restored.slot.start, 605);
    assert.deepEqual(final.unplaced, firstSnapshot.value.unplaced.filter(row => row.id === "second-talk"));

    // Publish only after the entire example checks out; never replace a caller's files.
    fs.mkdirSync(out);
    for (const name of names) {
      fs.copyFileSync(path.join(scratch, name), path.join(out, name), fs.constants.COPYFILE_EXCL);
    }
    console.log("First closure: talk and second-talk deferred.");
    console.log(`Second closure: ${restored.id} restored in ${restored.room_id} at ${time(restored.slot.start)}.`);
    console.log(`Still deferred: ${final.unplaced.map(row => row.id).join(", ")}.`);
    console.log(`Reports and timetables: ${out}`);
  } finally {
    fs.rmSync(scratch, {recursive: true, force: true});
  }
}

const args = process.argv.slice(2);
if (args.length !== 2 || args.some(arg => arg.length === 0)) {
  console.error("Usage: node tools/demo-room-recovery.cjs PROGRAM.jarr NEW_OUTPUT_DIRECTORY");
  process.exitCode = 2;
} else {
  try {
    demo(path.resolve(args[0]), path.resolve(args[1]));
  } catch (error) {
    console.error(`Recovery demo: ${error.message}`);
    process.exitCode = 1;
  }
}
