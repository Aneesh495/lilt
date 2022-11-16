#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
package=${PYRET_NPM_DIR:-"$root/node_modules/pyret-npm"}
compiler="$package/pyret-lang"
[ -f "$compiler/build/phaseA/pyret.jarr" ] || {
  printf '%s\n' "Install pyret-npm@0.1.30 or set PYRET_NPM_DIR." >&2
  exit 2
}
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT HUP INT TERM
cd "$root"
# The published CLI uses a local socket server. Batch mode also works on
# runners that restrict listening sockets.
node "$compiler/build/phaseA/pyret.jarr" \
  --run "$root/examples/water-leak.arr" \
  --builtin-arr-dir "$compiler/src/arr/trove" \
  --builtin-js-dir "$compiler/src/js/trove" \
  --compiled-dir "$scratch/compiled" \
  --outfile "$scratch/workshop.jarr" \
  -type-check --checks all -no-display-progress >"$scratch/verification.log" 2>&1 || {
    cat "$scratch/verification.log" >&2
    exit 1
  }
cat "$scratch/verification.log"
grep -Fq "Workshop starts 65 minutes after 09:00" "$scratch/verification.log"
grep -Fq "Looks shipshape, all 9 tests passed, mate!" "$scratch/verification.log"
