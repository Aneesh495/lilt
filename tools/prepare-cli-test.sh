#!/bin/sh
# Preserve each suite's usual binary location and independent fixtures.
set -eu
case $# in
  1)
    here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
    exec sh "$here/build-cli.sh" "$1"
    ;;
  2)
    case $2 in
      /*) ;;
      *) printf '%s\n' 'Shared test artifact must be an absolute path.' >&2; exit 2 ;;
    esac
    [ -f "$2" ] && [ -s "$2" ] || {
      printf 'Shared test artifact is missing or empty: %s\n' "$2" >&2
      exit 2
    }
    ln -s -- "$2" "$1"
    ;;
  *) printf '%s\n' 'Usage: prepare-cli-test.sh OUTPUT [SHARED_ARTIFACT]' >&2; exit 2 ;;
esac
