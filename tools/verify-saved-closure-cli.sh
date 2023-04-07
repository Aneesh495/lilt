#!/bin/sh
set -eu
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT HUP INT TERM
sh "$root/tools/prepare-cli-test.sh" "$scratch/lilt.jarr" "$@"
node "$root/tests/verify-closure-cli.cjs" "$root" "$scratch" "$scratch/lilt.jarr"
