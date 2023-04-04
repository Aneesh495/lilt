#!/bin/sh
set -eu
[ "$#" -eq 2 ] || { printf '%s\n' "Usage: check-pyret.sh PROGRAM CHECK_COUNT" >&2; exit 2; }
program=$1
count=$2
case $count in ''|*[!0-9]*) exit 2 ;; esac
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
package=${PYRET_NPM_DIR:-"$root/node_modules/pyret-npm"}
compiler="$package/pyret-lang"
[ -f "$compiler/build/phaseA/pyret.jarr" ] || {
  printf '%s\n' "Run npm ci --ignore-scripts from the checkout, or set PYRET_NPM_DIR." >&2
  exit 2
}
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT HUP INT TERM
cd "$root"
# The published CLI uses a local socket server. Batch mode also works on
# runners that restrict listening sockets.
node "$compiler/build/phaseA/pyret.jarr" \
  --build-runnable "$root/$program" \
  --standalone-file "$compiler/src/js/base/handalone.js" \
  --builtin-arr-dir "$compiler/src/arr/trove" \
  --builtin-js-dir "$compiler/src/js/trove" \
  --builtin-js-dir "$root/runtime" \
  --compiled-dir "$scratch/compiled" \
  --outfile "$scratch/program.jarr" \
  -type-check --checks all -no-display-progress >"$scratch/build.log" 2>&1 || {
    cat "$scratch/build.log" >&2
    exit 1
  }
sh "$root/tools/run-cli.sh" "$scratch/program.jarr" >"$scratch/verification.log" 2>&1 || {
  cat "$scratch/verification.log" >&2
  exit 1
}
cat "$scratch/verification.log"
grep -Fq "Looks shipshape, all $count tests passed, mate!" "$scratch/verification.log"
