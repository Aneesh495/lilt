#!/bin/sh
set -eu

case $# in
  0) group=all ;;
  1) group=$1 ;;
  *) group= ;;
esac
case $group in
  all|typed|cli) ;;
  *) printf '%s\n' 'Usage: verify-all.sh [all|typed|cli]' >&2; exit 2 ;;
esac

here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
root=$(dirname -- "$here")
cli_count=0
typed_count=0

if [ "$group" != typed ]; then
  node --test "$root/tests/build-output.cjs"
  scratch=$(mktemp -d)
  trap 'rm -rf -- "$scratch"' EXIT HUP INT TERM
  program="$scratch/lilt.jarr"
  printf '%s\n' 'Building one CLI artifact for all integration suites.'
  sh "$here/build-cli.sh" "$program"

  for suite in \
    verify-recourse-cli.sh \
    verify-robust-cli.sh \
    verify-policy-cli.sh \
    verify-capacity-cli.sh \
    verify-cli.sh \
    verify-apply-repair-cli.sh \
    verify-batch-cli.sh \
    verify-batch-equipment-cli.sh \
    verify-batch-json-cli.sh \
    verify-batch-pruned-cli.sh \
    verify-equipment-bookings-cli.sh \
    verify-explain-equipment-cli.sh \
    verify-next-incident-cli.sh \
    verify-report-cli.sh \
    verify-retry-incident-cli.sh \
    verify-room-closure-cli.sh \
    verify-room-closures-cli.sh \
    verify-saved-closure-cli.sh; do
    printf 'CLI: %s\n' "$suite"
    sh "$here/$suite" "$program"
    cli_count=$((cli_count + 1))
  done
  printf '%s\n' 'CLI: recovery-demo.cjs'
  node "$root/tests/recovery-demo.cjs" "$program"
  cli_count=$((cli_count + 1))
fi

if [ "$group" != cli ]; then
  for suite in \
    verify-priority.sh \
    verify-capacity.sh \
    verify-apply-repair.sh \
    verify-batch-bounds.sh \
    verify-batch-resources.sh \
    verify-batch.sh \
    verify-equipment-bookings.sh \
    verify-gaps.sh \
    verify-input.sh \
    verify-plan.sh \
    verify-retry-repair.sh \
    verify-room-closure.sh \
    verify-room-closures.sh \
    verify-rooms.sh \
    verify-search-effort.sh \
    verify-unplaced-reasons.sh \
    verify-workshop.sh; do
    printf 'Pyret: %s\n' "$suite"
    sh "$here/$suite"
    typed_count=$((typed_count + 1))
  done
fi

printf 'Lilt verification passed: %s CLI and %s typed/example suites.\n' "$cli_count" "$typed_count"
