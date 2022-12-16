# Lilt

Lilt repairs room schedules after a venue becomes unavailable. The first
example moves a displaced workshop to the only feasible opening in a
replacement room without disturbing existing commitments.

## Run the first example

With Node.js 24 and npm, install the pinned Pyret compiler and run:

```sh
npm install --no-save --ignore-scripts pyret-npm@0.1.30
sh tools/verify-workshop.sh
```

The command type-checks the Pyret sources, runs the workshop example, and
requires the expected result and nine passing checks. The expected move
is from 10:00 to 10:05. It needs no calendar service or credentials.
If the compiler is installed outside the checkout, set `PYRET_NPM_DIR`
to its package directory. The verification script uses batch compilation
so the compiler does not need a background socket.

See [the design](DESIGN.md) for interval boundaries, the objective, and
the next implementation slices.

Run the gap solver comparison suite with `sh tools/verify-gaps.sh`. It
compares the result against the exhaustive planner on 840 small fixtures,
including touching and overlapping reservations, exact fits, and windows
with no capacity.

To try the multiple-room scenario, run `sh tools/verify-rooms.sh`. Lilt
chooses Alder at 10:05: Oak is too small, Birch lacks a projector, and
Maple opens later. Existing bookings stay fixed.

The multiple-room example also prints why rooms were ruled out and the
best start and shift offered by each feasible room.

## Schedule input

`examples/venue-change.json` is the same workshop as a versioned data
file. Run `sh tools/verify-input.sh` to type-check the loader, load that
file from disk, and exercise both valid and rejected inputs. File input
is currently exposed through `src/input.arr`; there is no command-line
interface yet.
