#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
out=$(sh "$here/check-pyret.sh" examples/water-leak.arr 9)
printf '%s\n' "$out"
printf '%s\n' "$out" | grep -Fq "Workshop starts 65 minutes after 09:00"
