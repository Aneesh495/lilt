#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT HUP INT TERM
sh "$root/tools/prepare-cli-test.sh" "$scratch/lilt.jarr" "$@"
cp "$root/examples/large-joint-repair.json" "$scratch/large schedule.json"
cp "$root/examples/joint-repair.json" "$scratch/reference-small.json"
cd "$scratch"
node - <<'JS'
const fs = require('node:fs');
const read = name => JSON.parse(fs.readFileSync(name, 'utf8'));
const write = (name, doc) => fs.writeFileSync(name, JSON.stringify(doc));
const toReference = ({state_limit, ...doc}) => ({...doc, version: 2, search_limit: 100000});
const toPruned = ({search_limit, ...doc}) => ({...doc, version: 3, state_limit: 100});
const large = read('large schedule.json');
const small = toPruned(read('reference-small.json'));
write('reference-large.json', toReference(large));
write('small.json', small);
write('small-reversed.json', {...small, rooms: [...small.rooms].reverse(),
  requests: [...small.requests].reverse()});
write('partial.json', {...small, rooms: small.rooms.slice(0, 1)});
write('empty.json', {...small, requests: [], rooms: [], state_limit: 1});
// The first incumbent is reached at state nine. A traversal that has not
// finished certification must not print it as an authoritative answer.
write('limited.json', {...large, state_limit: 9});
write('bad-limit.json', {...small, state_limit: 0});
write('fractional.json', {...small, state_limit: 3.5});
const {state_limit, ...withoutLimit} = small;
write('old-limit-field.json', {...withoutLimit, search_limit: 100});
JS

run() {
  expect=$1
  shift
  set +e
  node "$root/tools/run-cli-test.cjs" "$root/tools/run-cli.sh" "$scratch/lilt.jarr" "$@" >stdout 2>stderr
  status=$?
  set -e
  if [ "$status" -ne "$expect" ]; then
    printf 'Expected exit %s, got %s: %s\n' "$expect" "$status" "$*" >&2
    cat stdout stderr >&2
    exit 1
  fi
}
fail_only() {
  grep -Fxq "$1" stderr
  [ ! -s stdout ]
}

run 0 plan-batch-pruned 'large schedule.json'
for id in A B C D E F G H; do
  printf 'Assigned "%s": "%s" [0, 1)\n' "$id" "$id"
done >expected
printf '%s\n' 'Total shift: 0 minutes' >>expected
cmp expected stdout
[ ! -s stderr ]
run 4 plan-batch reference-large.json
fail_only 'lilt: search limit exceeded; no optimal plan is certified'
run 4 plan-batch-pruned limited.json
fail_only 'lilt: state limit exceeded; no optimal plan is certified'
run 3 plan-batch-pruned partial.json
printf '%s\n' 'Assigned "fixed": "Alpha" [0, 10)' 'Unplaced: "flexible"' \
  'Total shift: 0 minutes' >expected
cmp expected stdout
[ ! -s stderr ]
run 0 plan-batch reference-small.json
cp stdout expected
[ ! -s stderr ]
run 0 plan-batch-pruned small.json
cmp expected stdout
[ ! -s stderr ]
run 0 plan-batch-pruned small-reversed.json
cmp expected stdout
[ ! -s stderr ]
run 0 plan-batch-pruned empty.json
printf '%s\n' 'Total shift: 0 minutes' >expected
cmp expected stdout
[ ! -s stderr ]
run 2 plan-batch-pruned old-limit-field.json
fail_only 'lilt: $.state_limit is required'
run 2 plan-batch-pruned fractional.json
fail_only 'lilt: $.state_limit must be a bounded whole number'
run 2 plan-batch-pruned bad-limit.json
fail_only 'lilt: invalid schedule: state limit must be between 1 and 100000'
run 2 plan-batch-pruned reference-small.json
fail_only 'lilt: unsupported pruned batch schedule version: 2'
run 2 plan-batch small.json
fail_only 'lilt: unsupported batch schedule version: 3'
run 0 --help
grep -Fxq '       lilt plan-batch-pruned BATCH.json' stdout
[ ! -s stderr ]
printf '%s\n' 'Lilt pruned batch CLI: 14 scenarios verified.'
