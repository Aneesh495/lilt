#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT HUP INT TERM
sh "$root/tools/prepare-cli-test.sh" "$scratch/lilt.jarr" "$@"
cp "$root/examples/venue-change.json" "$scratch/schedule with spaces.json"
cp "$root/tests/fixtures/"*.json "$scratch/"
mkdir "$scratch/directory"
mkfifo "$scratch/pipe"
cd "$scratch"

run() {
  expect=$1
  shift
  set +e
  node "$root/tools/run-cli-test.cjs" "$root/tools/run-cli.sh" "$scratch/lilt.jarr" "$@" >"$scratch/stdout" 2>"$scratch/stderr"
  status=$?
  set -e
  if [ "$status" -ne "$expect" ]; then
    printf 'Expected exit %s, got %s\n' "$expect" "$status" >&2
    cat "$scratch/stdout" "$scratch/stderr" >&2
    exit 1
  fi
}

run 0 --help
grep -Fxq 'Usage: lilt plan SCHEDULE.json' stdout
[ ! -s stderr ]
run 0 plan 'schedule with spaces.json'
grep -Fxq 'Assigned: Alder at minute 65' stdout
grep -Fxq 'Birch: missing equipment: projector' stdout
[ ! -s stderr ]
run 3 plan no-opening.json
grep -Fxq 'No compatible room has a complete opening' stdout
grep -Fxq 'Iris: no opening for the full duration' stdout
[ ! -s stderr ]
run 2 plan truncated.json
grep -Fxq 'lilt: invalid JSON' stderr
[ ! -s stdout ]
run 2 plan invalid-window.json
grep -Fxq 'lilt: invalid schedule: invalid search window' stderr
[ ! -s stdout ]
for nonfile in absent.json directory pipe; do
  run 2 plan "$nonfile"
  grep -Fxq "lilt: not a readable regular file: $nonfile" stderr
  [ ! -s stdout ]
done
run 2
grep -Fxq 'lilt: Usage: lilt plan SCHEDULE.json' stderr
[ ! -s stdout ]
run 2 plan missing-extra.json unexpected
grep -Fxq 'lilt: Usage: lilt plan SCHEDULE.json' stderr
[ ! -s stdout ]
printf '%s\n' 'Lilt CLI: 10 scenarios verified.'
