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
