# Lilt architecture

Lilt repairs versions of a timetable, not an external calendar. A repair
takes an immutable source timetable and a set of closures. For a later
incident, the current snapshot is a new input: previously unplaced
bookings stay deferred unless the incident explicitly asks to retry them.

![Repair pipeline from original inputs through Pyret search, independent verification, and safe snapshot output](diagrams/repair-pipeline.svg)

The orange boxes are files or process outputs. The blue boxes make
scheduling decisions in Pyret. The green box is the small native
filesystem adapter. The diagram illustrates room closure and retry
commands; the single-event API has a smaller direct allocation path.
The feasibility command prints a summary instead of re-encoding a plan.
[Diagram source](diagrams/repair-pipeline.dot).

## From a timetable to a result

1. **Decode at the boundary.** [`incident-input.arr`](../src/incident-input.arr)
   checks the version, required fields, and value types before building
   typed records. [`app/lilt.arr`](../app/lilt.arr) dispatches commands and
   selects the stream and exit code. It does not choose meeting slots.
2. **Derive which meetings can move.** [`incident.arr`](../src/incident.arr)
   checks the original timetable and derives the displaced set from the
   normalized closures. Meetings that do not intersect an outage stay
   fixed, including their room and portable equipment reservations.
   [`snapshot.arr`](../src/snapshot.arr) admits selected deferred meetings
   to the retry set without automatically reintroducing the rest.
3. **Search and certify.** [`batch.arr`](../src/batch.arr) enumerates
   compatible starts, filters against occupied rooms and portable equipment,
   and explores a canonical walk. It maximizes assignments first, minimizes
   movement second, then uses traversal order to break ties. If it runs out
   of states, it reports exhaustion without emitting an incumbent as a plan.
4. **Check behavior independently.** [`verify.arr`](../src/verify.arr)
   checks assignments and omissions against the original job and venue
   records. It checks room fit, interval collisions, exclusive equipment, and
   the reported movement. For a saved report,
   [`report-input.arr`](../src/report-input.arr) checks the wire structure
   and retained rows before passing the saved plan to that feasibility check.
   It does not run the optimizer or certify optimality.
5. **Project, then write.** [`snapshot.arr`](../src/snapshot.arr) applies
   accepted assignments to the original booking records and keeps deferred
   records separate. It preserves requirements even when a time or room
   changes. [`batch-json.arr`](../src/batch-json.arr) encodes the typed
   outcome. The native writer sees only a destination and serialized
   bytes, not schedules or search state.

## Invariants and failure boundaries

| Boundary | Contract |
| --- | --- |
| Time | Integer minutes; intervals include their start and exclude their end. |
| Fixed bookings | Every retained booking keeps its room, interval, and resource claims. |
| Candidate selection | Capacity, installed equipment, blocked intervals, and exclusive portable items constrain placement. |
| Search limits | The bound counts visited search states, not elapsed time. Exhaustion emits no plan. |
| Feasibility | Every in-scope request appears exactly once as placed or unplaced. The checker recomputes movement. |
| Retry | Only explicitly selected deferred IDs are reconsidered; an unselected record stays deferred. |
| Output | A complete or partial snapshot can be written to stdout. With `--output FILE`, the parent directory must exist and the destination must be new. |

The file writer creates the complete payload beside its destination and
publishes it by hard link. On a filesystem that supports hard links,
the destination either receives the whole new snapshot or rejects an
existing name, including a symlink. The command does not promise crash
durability, transactionality across several outputs, or protection
against another application changing an input between separate CLI calls.
Do not use shell redirection when preserving an existing file matters.

A report is not a signed certificate. To verify a saved plan, keep the
original inputs, and do not substitute the timetable extracted from the
report. The checker establishes feasibility for those inputs. It does
not attest who produced a report, whether a better feasible plan exists,
or whether reported effort counters are accurate.

## Where to change things

- Modify a **wire shape** in its decoder and encoder together. Extend
  the corresponding CLI suite with old-schema compatibility and a malformed
  fixture. Input, report, and snapshot versions are independent.
- Modify an **eligibility rule** in the typed planner and independent
  feasibility check. Use the exhaustive oracle for small fixtures before
  relying on the pruned search, then exercise the CLI that exposes it.
- Modify **incident handling** in the preparation and projection layers.
  Keep explicit fixtures for touching windows, retained bookings, and
  deferred work. The two-incident quickstart is a useful end-to-end check.
- Modify a **filesystem behavior** in the native adapter or command
  boundary. Check the streams, exit code, existing-file guard, and a
  real output path with spaces from an unrelated working directory.

See [the detailed design](../DESIGN.md) for canonical traversal, pruning,
wire contracts, and why the verifier may accept a feasible nonoptimal
report. See [quickstart and verification](../README.md#quickstart-repair-verify-and-reopen)
for the runnable workflow and test commands.
