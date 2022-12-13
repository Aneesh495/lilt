#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
sh "$here/check-pyret.sh" tests/rooms.arr 24
out=$(sh "$here/check-pyret.sh" examples/venue-change.arr 11)
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -Fq "Workshop: Alder, minute 65 after 09:00"
printf '%s\n' "$out" | grep -Fxq "Birch: missing equipment: projector"
printf '%s\n' "$out" | grep -Fxq "Oak: short by 6 seats"
