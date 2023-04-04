#!/bin/sh
set -eu
[ "$#" -ge 1 ] || { printf '%s\n' 'Usage: run-cli.sh PROGRAM.jarr [ARGUMENTS]' >&2; exit 2; }
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
package=${PYRET_NPM_DIR:-"$root/node_modules/pyret-npm"}
if [ ! -d "$package" ]; then
  printf '%s\n' 'Run npm ci --ignore-scripts from the checkout, or set PYRET_NPM_DIR.' >&2
  exit 2
fi
package=$(CDPATH= cd -- "$package" && pwd)
# The pinned compiler inlines Pyret but resolves Node dependencies at runtime.
NODE_PATH="$(dirname -- "$package"):$package/node_modules:$package/pyret-lang/node_modules${NODE_PATH:+:$NODE_PATH}"
export NODE_PATH
program=$1
shift
case $program in /*) ;; *) program="$(pwd -P)/$program" ;; esac
exec node "$program" "$@"
