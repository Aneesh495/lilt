#!/bin/sh
# Emit an archive of one exact tracked commit, never the working directory.
set -eu
[ "$#" -eq 1 ] || { echo 'Usage: package-source.sh COMMIT' >&2; exit 2; }
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
commit=$(git -C "$root" rev-parse --verify "$1^{commit}")
scratch=$(mktemp -d)
trap 'rm -rf -- "$scratch"' EXIT HUP INT TERM
git -C "$root" -c tar.umask=0022 archive --format=tar --prefix=lilt/ "$commit" > "$scratch/source.tar"
gzip -n -c "$scratch/source.tar"
