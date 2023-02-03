#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
sh "$here/check-pyret.sh" tests/unplaced-reasons.arr 20
