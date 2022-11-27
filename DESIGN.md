# Lilt: room schedule repair

Lilt helps an organizer recover when a room becomes unavailable without
rebuilding a whole schedule. Its first core operation proposes a time for a
single displaced event while treating other commitments as fixed.

The planner uses integer-minute offsets from an agreed base instant. All
intervals are half-open, so an event may start exactly when another ends.
Among feasible starts in the input window, choose the smallest absolute
movement from the preferred start, breaking ties toward the earlier minute.
Invalid input is distinct from lack of capacity. The initial exhaustive
implementation is a correctness reference; a later gap-based planner can
be compared against it before optimizing. Calendar and time-zone conversion
belong at the input boundary, not in this search.

The next slices are blocked-window normalization, deterministic multi-room
ranking, structured notices, and a replayable end-to-end fixture with
expected output. No network services or real calendar data are required.

## Gap search

The faster solver sorts blocks by start, walks their union, and emits
positive-width free gaps. It clips blocks at the search window and folds
together nested, duplicate, and touching reservations without allocating a
minute-by-minute occupancy table. For a gap `[a, b)` and length `d`, starts
are precisely the integer minutes from `a` through `b - d` inclusive.
The closest start in that interval is the preferred minute clamped to
its endpoints. Comparing those starts across gaps therefore preserves
the exhaustive solver's objective and tie rule.

The exhaustive solver remains an independent oracle for the gap algorithm.
Both share only the validation of input values. The deterministic comparison
covers 12 sets of blocks, seven durations, and ten preferred minutes per set.
