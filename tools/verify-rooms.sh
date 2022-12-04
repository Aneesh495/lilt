#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
sh "$here/check-pyret.sh" tests/rooms.arr 18
out=$(sh "$here/check-pyret.sh" examples/venue-change.arr 9)
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -Fq "Workshop: Alder, minute 65 after 09:00"
