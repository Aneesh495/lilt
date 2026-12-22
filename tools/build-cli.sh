#!/bin/sh
set -eu
[ "$#" -eq 1 ] || { printf '%s\n' 'Usage: build-cli.sh OUTPUT.jarr' >&2; exit 2; }
case $1 in /*) output=$1 ;; *) output="$(pwd -P)/$1" ;; esac
if [ -L "$output" ] || { [ -e "$output" ] && [ ! -f "$output" ]; }; then
  printf 'Build output must name a regular file: %s\n' "$output" >&2
  exit 2
fi

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
package=${PYRET_NPM_DIR:-"$root/node_modules/pyret-npm"}
compiler="$package/pyret-lang"
[ -f "$compiler/build/phaseA/pyret.jarr" ] || {
  printf '%s\n' 'Run npm ci --ignore-scripts from the checkout, or set PYRET_NPM_DIR.' >&2
  exit 2
}

scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT HUP INT TERM
node "$compiler/build/phaseA/pyret.jarr" \
  --build-runnable "$root/app/lilt.arr" \
  --standalone-file "$compiler/src/js/base/handalone.js" \
  --builtin-arr-dir "$compiler/src/arr/trove" \
  --builtin-js-dir "$compiler/src/js/trove" \
  --builtin-js-dir "$root/runtime" \
  --compiled-dir "$scratch/compiled" \
  --outfile "$scratch/lilt.jarr" \
  -type-check --checks none -no-display-progress >"$scratch/build.log" 2>&1 || {
    cat "$scratch/build.log" >&2
    exit 1
  }
[ -s "$scratch/lilt.jarr" ] || { cat "$scratch/build.log" >&2; exit 1; }
cp -- "$scratch/lilt.jarr" "$output"
