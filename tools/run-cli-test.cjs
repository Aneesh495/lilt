/* A blocked local read must fail the suite rather than hang the runner. */
const { spawnSync } = require("node:child_process");
const result = spawnSync("sh", process.argv.slice(2), {
  stdio: "inherit",
  timeout: 10000,
  killSignal: "SIGKILL",
});
if (result.error) {
  console.error(`CLI verification could not complete: ${result.error.message}`);
  process.exitCode = 124;
} else {
  process.exitCode = result.status === null ? 125 : result.status;
}
