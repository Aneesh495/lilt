#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT HUP INT TERM
sh "$root/tools/prepare-cli-test.sh" "$scratch/lilt.jarr" "$@"
cp "$root/examples/joint-repair.json" "$scratch/batch schedule.json"
cp "$root/examples/venue-change.json" "$scratch/single.json"
# Derive tightly controlled input variants from the successful fixture.
node - <<'JS' "$scratch"
const fs = require('node:fs');
const out = process.argv[2];
const base = () => JSON.parse(fs.readFileSync(out + '/batch schedule.json', 'utf8'));
const cases = {
  partial: doc => { doc.rooms.pop(); },
  empty: doc => { doc.rooms = []; },
  'empty-batch': doc => { doc.requests = []; },
  limited: doc => { doc.search_limit = 5; },
  reversed: doc => { doc.requests.reverse(); doc.rooms.reverse(); },
  'bad-nested': doc => { doc.requests[1].meeting.duration = 1.5; },
  'duplicate-id': doc => { doc.requests[1].id = doc.requests[0].id; },
  'bad-limit': doc => { doc.search_limit = 0; },
  'escaped-id': doc => { doc.requests[1].id = 'line\nbreak'; },
};
for (const [name, mutate] of Object.entries(cases)) {
  const doc = base();
  mutate(doc);
  fs.writeFileSync(out + '/' + name + '.json', JSON.stringify(doc));
}
fs.writeFileSync(out + '/broken.json', '{');
JS
mkdir "$scratch/directory"
cd "$scratch"

run() {
  expect=$1
  shift
  set +e
  node "$root/tools/run-cli-test.cjs" "$root/tools/run-cli.sh" "$scratch/lilt.jarr" "$@" >stdout 2>stderr
  status=$?
  set -e
  if [ "$status" -ne "$expect" ]; then
    printf 'Expected exit %s, got %s\n' "$expect" "$status" >&2
    cat stdout stderr >&2
    exit 1
  fi
}

run 0 plan-batch 'batch schedule.json'
printf '%s\n' 'Assigned "fixed": "Alpha" [0, 10)' 'Assigned "flexible": "Beta" [0, 10)' \
  'Total shift: 0 minutes' >expected
cmp expected stdout
[ ! -s stderr ]
run 0 plan-batch reversed.json
cmp expected stdout
[ ! -s stderr ]
run 3 plan-batch partial.json
grep -Fxq 'Assigned "fixed": "Alpha" [0, 10)' stdout
grep -Fxq 'Unplaced: "flexible"' stdout
[ ! -s stderr ]
run 3 plan-batch empty.json
grep -Fxq 'Unplaced: "fixed"' stdout
grep -Fxq 'Unplaced: "flexible"' stdout
! grep -Fq 'Assigned ' stdout
[ ! -s stderr ]
run 0 plan-batch empty-batch.json
printf '%s\n' 'Total shift: 0 minutes' >empty-expected
cmp empty-expected stdout
[ ! -s stderr ]
run 4 plan-batch limited.json
grep -Fxq 'lilt: search limit exceeded; no optimal plan is certified' stderr
[ ! -s stdout ]
run 2 plan-batch bad-nested.json
grep -Fxq 'lilt: $.requests[1].meeting.duration must be a bounded whole number' stderr
[ ! -s stdout ]
run 2 plan-batch duplicate-id.json
grep -Fxq 'lilt: invalid schedule: duplicate request ID: fixed' stderr
[ ! -s stdout ]
run 2 plan-batch bad-limit.json
grep -Fxq 'lilt: invalid schedule: search limit must be between 1 and 100000' stderr
[ ! -s stdout ]
run 2 plan-batch single.json
grep -Fxq 'lilt: unsupported batch schedule version: 1' stderr
[ ! -s stdout ]
run 2 plan 'batch schedule.json'
grep -Fxq 'lilt: unsupported schedule version: 2' stderr
[ ! -s stdout ]
run 0 plan-batch escaped-id.json
grep -Fxq 'Assigned "line\nbreak": "Beta" [0, 10)' stdout
[ "$(wc -l < stdout)" -eq 3 ]
[ ! -s stderr ]
run 2 plan-batch broken.json
grep -Fxq 'lilt: invalid JSON' stderr
[ ! -s stdout ]
run 2 plan-batch directory
grep -Fxq 'lilt: not a readable regular file: directory' stderr
[ ! -s stdout ]
run 2 plan-batch
grep -Fq 'lilt: Usage: lilt plan SCHEDULE.json' stderr
[ ! -s stdout ]
printf '%s\n' 'Lilt batch CLI: 15 scenarios verified.'
