#!/bin/sh
set -eu

if [ "$#" -ne 1 ] || [ -z "$1" ]; then
  printf '%s\n' 'Usage: npm run demo -- NEW_OUTPUT_DIRECTORY' >&2
  exit 2
fi
if [ -e "$1" ] || [ -L "$1" ]; then
  printf 'Recovery demo: output already exists: %s\n' "$1" >&2
  exit 1
fi

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
sh "$here/build-cli.sh" "$scratch/lilt.jarr"
node "$here/demo-room-recovery.cjs" "$scratch/lilt.jarr" "$1"
