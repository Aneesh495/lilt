const assert = require("node:assert/strict");
const fs = require("node:fs");
const os = require("node:os");
const path = require("node:path");
const { spawnSync } = require("node:child_process");
const { test } = require("node:test");

test("build output must name a file, not a directory or symlink", () => {
  const scratch = fs.mkdtempSync(path.join(os.tmpdir(), "lilt-build-output-"));
  try {
    // Isolate the shell wrapper's output contract from the real compiler.
    // Hosted CI still type-checks the actual Pyret program.
    const packageDir = path.join(scratch, "fixture-package");
    const compiler = path.join(packageDir, "pyret-lang", "build", "phaseA");
    fs.mkdirSync(compiler, { recursive: true });
    fs.writeFileSync(path.join(compiler, "pyret.jarr"),
      'require("node:fs").writeFileSync(process.argv[process.argv.indexOf("--outfile")+1], "fixture");');
    const directory = path.join(scratch, "output-dir");
    fs.mkdirSync(directory);
    const target = path.join(scratch, "prior.jarr");
    fs.writeFileSync(target, "previous");
    const symlink = path.join(scratch, "output-link");
    fs.symlinkSync(target, symlink);
    const run = output => spawnSync("sh", [path.join(__dirname, "../tools/build-cli.sh"), output], {
      encoding: "utf8", env: { ...process.env, PYRET_NPM_DIR: packageDir }
    });
    assert.equal(run(directory).status, 2);
    assert.deepEqual(fs.readdirSync(directory), []);
    assert.equal(run(symlink).status, 2);
    assert.equal(fs.readFileSync(target, "utf8"), "previous");
    const file = path.join(scratch, "new file.jarr");
    assert.equal(run(file).status, 0);
    assert.equal(fs.readFileSync(file, "utf8"), "fixture");
    assert.equal(run(target).status, 0);
    assert.equal(fs.readFileSync(target, "utf8"), "fixture");
  } finally {
    fs.rmSync(scratch, { recursive: true, force: true });
  }
});
