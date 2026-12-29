#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$root"
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT HUP INT TERM
unset PYRET_NPM_DIR NODE_PATH
commit=$(git rev-parse HEAD)
sh tools/package-source.sh "$commit" > "$scratch/one.tar.gz"
sh tools/package-source.sh "$commit" > "$scratch/two.tar.gz"
cmp "$scratch/one.tar.gz" "$scratch/two.tar.gz"
python3 tests/source-package.py "$commit" "$scratch/one.tar.gz" > "$scratch/manifest.json"
# Only extract the independently compared, locally generated tracked archive.
mkdir "$scratch/detached package"
tar -xzf "$scratch/one.tar.gz" -C "$scratch/detached package"
installed="$scratch/detached package/lilt"
test ! -e "$installed/.git"
test ! -e "$installed/node_modules"
( cd "$installed"; npm ci --offline --ignore-scripts --no-audit --no-fund )
sh tools/build-cli.sh "$scratch/source.jarr"
sh "$installed/tools/build-cli.sh" "$scratch/installed.jarr"
input=examples/recourse-campaign.json
sh tools/run-cli.sh "$scratch/source.jarr" plan-batch-recourse --json "$input" > "$scratch/source.json"
( cd "$installed"; sh tools/run-cli.sh "$scratch/installed.jarr" plan-batch-recourse --json "$input" > "$scratch/installed.json"
  sh tools/run-cli.sh "$scratch/installed.jarr" verify-batch-recourse "$input" "$scratch/source.json" )
cmp "$scratch/source.json" "$scratch/installed.json"
# A semantically identical but byte-different input must not replay the original receipt.
cp "$installed/$input" "$scratch/foreign.json"
printf '\n' >> "$scratch/foreign.json"
status=0
sh "$installed/tools/run-cli.sh" "$scratch/installed.jarr" verify-batch-recourse "$scratch/foreign.json" "$scratch/source.json" >"$scratch/foreign.log" 2>&1 || status=$?
test "$status" -eq 2
grep -F 'recourse report source digest mismatch' "$scratch/foreign.log"
# Independently compile both copies and compare the hard v10 cohort receipt.
joint_input=examples/joint-recourse-campaign.json
sh tools/run-cli.sh "$scratch/source.jarr" plan-batch-joint-recourse --json "$joint_input" > "$scratch/joint-source.json"
( cd "$installed"; sh tools/run-cli.sh "$scratch/installed.jarr" plan-batch-joint-recourse --json "$joint_input" > "$scratch/joint-installed.json"
  sh tools/run-cli.sh "$scratch/installed.jarr" verify-batch-joint-recourse "$joint_input" "$scratch/joint-source.json" )
cmp "$scratch/joint-source.json" "$scratch/joint-installed.json"
# Exercise the complete independent recourse campaign on the separately compiled install.
sh "$installed/tools/verify-recourse-cli.sh" "$scratch/installed.jarr"
python3 - "$scratch/manifest.json" <<'PY'
import json,sys
m=json.load(open(sys.argv[1]))
print("Verified deterministic detached source archive:", m["commit"], m["tree"], m["archive_sha256"], len(m["files"]), "tracked files")
print("Locked detached build, byte-identical native recourse report and source-bound replay passed.")
PY
