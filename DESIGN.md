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

The single-event allocator is the starting point for the batch and
incident workflows described below. For the end-to-end data flow, see the
[architecture overview](docs/architecture.md). No network services or real
calendar data are required.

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

## Choosing a replacement room

The single-event allocator first validates the meeting and the complete room
catalogue. Room IDs identify physical rooms and must be unique. Capacity and
all required equipment are hard constraints. Equipment names compare exactly;
the allocator does not infer that two names are synonyms.

Each compatible room delegates time selection to the gap solver. The
allocator compares its best start against the best starts in the other rooms
using `(|start - preferred|, start, room ID)`. A lexicographic comparison
makes the result independent of catalogue order. An invalid input is distinct
from a valid catalogue in which no compatible room has a complete opening.
The allocator does not move existing reservations or book a room externally.

## Explaining a decision

The allocator emits one typed assessment for each validated room. It records
both a seat shortfall and the distinct missing equipment, a compatible room
without a full opening, or a concrete offer with its start and absolute shift.
The same pass selects the winner, so there is no second ranking implementation
to drift from the trace. Assessment output is ordered by room ID and missing
equipment by name, even when the input catalogue is reordered. Invalid plans
return an error with an empty trace rather than plausible-looking partial
evidence. The plain-text renderer consumes that typed trace without recomputing
availability or constraints.

## Schedule input version 1

The outer JSON object requires an integer `version` of 1, a `meeting`
object, and a `rooms` array. The meeting supplies a `window` with
`start` and `stop`, a `duration`, a `preferred` start, an `attendees`
count, and an `equipment` array. Each room supplies an `id`, `seats`,
`equipment`, and a `blocked` array of intervals with `start` and
`stop`. Arrays may be empty. Unrecognized fields are not used. Times are
offsets in minutes from a shared base, not timestamps or local clock times.

Required field names, JSON types, and numeric bounds are checked before a
plan reaches the solver. Numbers must be whole after JSON parsing and lie
between -2147483647 and 2147483647 inclusive. Field errors name the value's
path and use zero-based array indexes. Room IDs and equipment names are
nonempty strings. Rules about positive capacity, interval ordering, and
unique room IDs stay in the domain validator, so Pyret callers and file
callers share the same rules. A read failure, malformed JSON, invalid
plan, and a legitimate lack of capacity remain distinct outcomes.

## Command-line boundary

The compiled entry point parses arguments and prints either the shared
decision trace or user-facing diagnostics. It classifies invalid input
separately from a valid schedule with no compatible opening. The CLI
checks for a regular file before attempting to read, so a directory or
named pipe does not reach the JSON reader. The small native adapter gives
the pinned compiler typed signatures for its existing implementations;
the argument handling, parsing and scheduling remain in Pyret.

## Joint repairs for multiple displaced requests

The Pyret API `batch.plan(requests, catalogue, limit)` is a bounded exact
reference solver. It validates both catalogues, enumerates all integral
placements for each request after checking the room's capacity, equipment,
and existing reservations, then considers both taking a placement and
leaving the request unplaced. Two placements in the same room may share an
endpoint but not a minute. Rooms are independent; this model does not yet
include cross-room equipment, attendee or organiser conflicts.

The objective is lexicographic: maximise the count placed; minimise total
absolute minute movement among those placed; then take the first plan in
canonical traversal order. Requests are traversed by ID, each request's
placements by start minute and then room ID, and skipping comes last.
Consequently permuting either input does not change a successful plan.
Keeping every candidate matters: the earliest preferred room for a
flexible meeting can be the only room available to the next meeting.

Before search, the product of (eligible starts across rooms + 1 for skip)
gives an upper bound on leaves. If it exceeds the caller's limit, the
solver returns `search-limit`, without claiming infeasibility or
optimality. Current bounds are eight requests, eight rooms and at most
100,000 leaves. The solver may decline problems which a pruned solver
could complete.


## Batch schedule input version 2

The `plan-batch` command accepts a JSON object with version 2, an integer
`search_limit`, a `rooms` array using the version 1 room schema, and a
`requests` array. Each request has an `id` and a nested `meeting` object
with the same shape as the version 1 meeting. Type errors identify the
nested path and request index. The solver validates duplicate identifiers,
rooms, scheduling bounds, and the search limit before returning a result.
Version 1 stays on `plan`; neither command guesses or silently coerces formats.

The CLI emits assigned intervals in canonical request order, then unplaced
request identifiers and the total absolute movement. Quoted identifiers
keep embedded line breaks inside one record. Status 0 means all supplied
requests were placed (including a valid empty batch), 2 means invalid
input, 3 means a certified optimum left some requests unplaced, and
4 means the conservative search limit prevented certification. Exit 4
emits only a diagnostic on standard error, never a best-looking plan
that downstream scripts could mistake for an optimum.

## Opt-in branch-and-bound planner

`batch.plan-pruned(requests, catalogue, limit)` uses the same validation,
placements, ordering and objective as the reference. It stops searching a
subtree if its assigned count plus remaining requests is below the
incumbent count, or if that sum only ties and the movement already paid
is at least the incumbent movement. Unassigned future requests can never
subtract movement. Because the traversal has not been reordered or
seeded with an out-of-order incumbent, any later equal-score plan also
loses the canonical tie.

The limit here counts visited search states, including the root, leaves
and pruned states. Enumerating placements and checking their collisions
are outside that count, so the limit is not a time cap. Exhaustion
returns `search-limit` even if a feasible incumbent was seen; the API
never returns an uncertified result. Eight mostly interchangeable jobs
have a worst-case leaf estimate of 9⁸, but the pruned planner certifies
the canonical full assignment within 100 states.

The CLI keeps these budgets in separate wire formats so that old inputs
cannot be silently reinterpreted. `plan-batch` requires version 2 and
`search_limit`, while `plan-batch-pruned` requires version 3 and
`state_limit`. The decoders share the room/request schema and the
scheduling constraints. Both commands share output and exit codes; the
diagnostic distinguishes reference search-limit refusal from state-limit
exhaustion. The version 3 CLI discards the incumbent on exhaustion, even
if the search found a full assignment but has not certified it.

### Measuring certification effort

`batch.plan-pruned-report` returns one of three results: `certified`
with the plan and measured effort, `uncertified` with effort only, or
`rejected` with a validation error and no counters. For a certified
search, the visited count is the initial budget minus the remaining
fuel. On exhaustion the visited count equals the budget; the first
state that cannot be entered is not counted. The budget can be exactly
used up without exhaustion if no other state needs to be visited.

The pruned count is a subset of visited states: one per node rejected by
the objective bound, not the number of descendants it avoids. Room
candidate generation and rejecting collisions do not increase either
counter. On the bundled eight-room example, the canonical walk enters
45 states and rejects 36 by the bound; a budget of 44 is uncertified.
The legacy Pyret API and text CLI discard the counters and otherwise
return the same outcomes as before.

### JSON CLI contract

The opt-in report translates the typed search result at the CLI boundary;
the planner does not depend on a wire format. An independent version 1
report schema represents certified complete and partial plans on stdout,
and input rejection or exhausted certification on stderr. The latter
never includes an incumbent. The diagnostics go to stderr even when
machine readable, so a script consuming stdout cannot accidentally parse
an unproved plan.

The Pyret encoder owns the field names, shape and exit classification.
The existing native adapter delegates string quoting to `JSON.stringify`
instead of treating a Pyret debug representation as a JSON string. All
serialized numeric fields are exact integers checked by the planner and
decoder. Tests parse actual process output, round-trip Unicode and control
characters, and ensure old callers still receive the same text.

## Shared portable resources

The typed resource planner adds exclusive named resources to a batch.
A resource claim denotes one portable item (for example, a camera kit),
not an equipment label permanently attached to a room. Two placements
conflict if their intervals overlap and either their rooms match or the
requests share a resource ID. Touching intervals do not conflict. The
room filter still checks seats, room equipment, and existing room
reservations before search. The opt-in Pyret API accepts existing portable equipment bookings as
described below. It does not model transit time or capacities above one.

Both exhaustive search and the bounded solver receive the same conflict
rule. Resource use only removes feasible branches: the maximum possible
future placed count and minimum possible additional movement bounds
remain admissible. Traversal order and the objective are unchanged.
Resource lookup is bounded by the existing eight-request limit and the
new cap of eight claims per request; claims are exact, nonempty IDs and
duplicates within one request are rejected.

The Pyret planner also exposes `plan-resources-report`, which shares
the same certification and effort contract as the room-only bounded
solver. The explicit `plan-batch-equipment --json` command accepts
version 4 input, requiring a per-request `resources` array in addition
to the room-fixed `meeting.equipment`. The decoder reports indexed
paths for invalid or repeated resource IDs. Report version 2 includes
resource IDs only on certified placements, sorted independently of
input order. Version 1 through 3 inputs, their CLI output, and existing
room-only search effort remain compatible.

### Existing portable equipment bookings

The typed Pyret entry point `plan-resources-with-bookings` accepts up to
64 fixed records of the form `resource-booking(id, span(start, stop))`.
IDs are exact nonempty strings and intervals use whole minutes. A
record removes any overlapping placement that claims its item, regardless
of room; endpoints may touch. Overlapping records for the same item
mean it is unavailable during their union, not that there are multiple
copies. An otherwise valid booking for an unclaimed item is harmless.
Invalid records reject the entire input before search.

The planner filters the existing, canonically ordered room/time options
before traversing the search tree. It does not add dummy requests or
charge the fixed bookings to the optimization objective. Removing
infeasible options preserves the admissibility of the existing search
bounds. The no-booking API delegates with an empty list, retaining
its output and effort. The CLI decodes a required `equipment_bookings`
array only for input v5. Entry paths identify invalid IDs and intervals,
and the bound is applied before traversing input entries. Input v4
decodes to the same typed plan with an empty booking list. Both wire
versions use report v2; fixed bookings are input constraints, not newly
placed requests, so they do not appear in the output plan.

### Why a request was not placed

The optional typed `batch.explain-resource-plan` entry point returns the
unchanged search report and one reason per unplaced request, ordered by
request ID. It uses the room/time choices before and after applying fixed
portable-equipment bookings, without enumerating options or searching twice:

| Reason | Meaning |
| --- | --- |
| `no-room-time` | No room and start met the request's constraints even before fixed portable-equipment bookings. |
| `fixed-equipment-booking` | Room/time choices existed, but fixed equipment bookings ruled them all out. |
| `not-selected` | At least one independently feasible option survived; the selected optimal batch omits the request. |

The last case is not a proof that the request is impossible in every
optimal plan. For example, two equally preferred meetings that claim
one tripod at the same time can tie; the canonical plan picks one.
A rejected or uncertified search returns no explanations, and a complete
plan has no omissions. No additional states are charged to the search.
The CLI still emits the existing report versions unchanged.

## Independent plan verification

The verifier consumes a plan and the exact requests, room catalogue, and
external equipment bookings that were supplied to the planner. It shares
the input-domain validators but does not reuse placement enumeration,
conflict closures, bounds, ranking, or the search budget.

```text
requests + rooms + fixed bookings ─┬─> planner ──> plan
                                    │                 │
                                    └─> verifier <────┘
                                          │
                                   feasible / failure
```

The verifier first checks input identity and interval validity. It inspects
each placement directly against its request and room, then compares it with
each previously accepted placement. Equipment claims come from the original
request. Finally it checks that the placed and omitted IDs partition the
request set and compares the recomputed shift against the reported shift.
It rejects results that contain no completed plan. The checks are bounded
by the size of the proposed plan, not by the number of possible starts, and
never imply optimality.

The saved-report CLI decodes only fields needed to verify feasibility.
It checks version, plan status, and the typed placement/omission ID
lists. At the boundary it compares each placement's resource labels
with the source request as an unordered list: repeated or invented
labels are errors. Neither version's reporting metadata (search effort
or omission reasons) participates in the verdict. A complete or partial
plan may be verified without rerunning the search.

## Room closure preparation

`incident.prepare-room-closures` translates one or more disruptions against
a full timetable into the existing resource-aware solver inputs. The single
closure entry point delegates to it with one typed room-closure value.

```text
original timetable + rooms + fixed equipment reservations
      |
      v
independent feasibility check of the original allocation
      |
      v
coalesce closure intervals per room; split the original timetable
      |
      +--> affected bookings become requests, preferred at original start
      |
      +--> everything else becomes fixed room and equipment reservations
      |
      v
existing planner runs on affected requests only
```

A room closure adds an interval, not removal of the room for the
whole timetable. After validating every closure, Lilt sorts each room's
intervals by start and coalesces adjacent and overlapping intervals, while
preserving real gaps. On a single traversal of the sorted timetable, each
booking is kept or displaced based on its room's closure union. An empty
list, an invalid interval, or an unknown room rejects the whole incident
set before planning. The same room may be selected
again after it reopens if it satisfies the request window. Booking and
room IDs are ordered canonically before deriving requests and held
slots. Existing immutable reservations are copied unchanged.
Preparation never mutates inputs or runs search. It rejects an invalid
baseline rather than inventing a displacement diagnosis for it.


### Room closure CLI boundary

`src/incident-input.arr` decodes version 6's singular `closure` field
and version 7's nonempty `closures` array into the same typed closure
list. Separate singular and plural commands reject the wrong version;
version 7 also rejects an ambiguous input containing both fields.
Indexed errors identify invalid array members. The decoders for
timetable entries, rooms, intervals, and portable claims are shared.
Duration and preferred start are derived from the actual slot, never
read from a second set of scheduling fields. The CLI asks the existing resource planner for
an explained exact repair and reuses the independent verifier on the
certified output before it reaches stdout.

The resulting report version 4 adds canonical `displaced` IDs and
`retained` allocations to the existing explained-plan shape. A client
can reconstruct the new timetable by joining retained allocations
and placements; unplaced IDs remain explicit. Uncertified and invalid
results omit all of these result fields, rather than representing a
partial search incumbent as a schedule. This route does not change
the batch planner or the batch report verifier.


### Independent verification of a saved repair

`verify-room-closure` and `verify-room-closures` decode their respective
original timetables and independently derive their retained allocations
and displaced requests. The report parser
canonicalizes both sets, compares the retained rows as complete typed
claims, and rejects omitted, repeated or invented partition members.
It shares the existing placement decoder, then delegates only the
rescheduling feasibility and accounting checks to `verify.check-feasible`.
The retained allocations become fixed room and portable-resource bookings.
No code in the verifier calls the search; a feasible nonminimal shift
passes, while a closure conflict or false shift total does not.
The timetable's state limit is parsed but not spent. The result is a
feasibility check against the supplied original, not an authenticity
signature or proof of the report's solver counters/reasons.

### Applying a typed repair

`snapshot.apply-repair` consumes the original timetable, rooms, outside
equipment reservations, closures, and typed proposed plan. It derives the
incident partition from that original and checks the proposal independently
before emitting any rows. It runs no search and accepts feasible partial or
nonoptimal proposals, not provisional or invalid ones.

After validation, a persistent ID index distinguishes replacements from
omissions. The projection visits original bookings in booking-ID order.
Retained bookings pass through unchanged. Replacements change only room
and actual slot; the original window, attendees, required room equipment, and
portable resource IDs survive. Omissions return as separate original
booking records for follow-up, never as active allocations. Both lists are
canonical even when the input or proposal arrives in another order.

The output is data for the caller, not a write to a live timetable. Keep
the original room catalogue and outside equipment calendar for subsequent
operations; neither temporary closures nor their derived blocked slots
become persistent state. The typed API does not decode a saved report.
For a file, independently compare its original and retained claims before
passing the parsed proposal to the typed projection.


### Applying a saved report from the CLI

`apply-room-closures` decodes a version 7 original and derives the
displaced/retained partition. The existing version 4 report reader compares
its claimed IDs, retained intervals and resource assignments with that
partition. The typed projection then checks feasibility before the encoder
writes any booking records. That second preparation keeps the typed
projection safe for callers that do not use the CLI.

The wire envelope identifies a separate versioned timetable snapshot.
Only active booking rows can be used as a future incident's timetable;
unplaced rows intentionally preserve their old slot for follow-up. Never
interpret those rows as live reservations or the snapshot as a self-contained
room and equipment calendar. Both input files are read-only, and failed
checks produce diagnostics on stderr, not a partial write on stdout.

### Chaining incidents without inheriting stale closures

`prepare-next-incident` combines two explicit inputs. The version 7
template supplies the new closures and the room and outside equipment
calendars; it must not also provide its own timetable. A version 1 snapshot
provides the active rows. Decoding both snapshot lists checks the status and
the uniqueness of booking IDs across the partition, then only the active
rows enter the ordinary incident decoder.

The same baseline validation used by the planner checks those rows against
the newly supplied calendars. The command emits the raw calendar, not the
prepared or derived blocked slots, so a removed incident closure cannot
leak into later repairs. Output is a standard version 7 input consumed
unchanged by the planner, saved-report verifier and snapshot exporter.
The archived omissions remain in the earlier snapshot; they are not
reservations and are not optimized again automatically.

### Opt-in retry of deferred requests

The retry API takes an existing typed snapshot and an explicit list of
IDs to reconsider, with or without a new closure. Without a closure, no
active booking can become a candidate; every active slot still goes
through validation and becomes a fixed reservation. It checks that booking IDs
are unique across the snapshot and that each selected ID occurs only
once and belongs to its deferred list. Active slots alone are passed
through incident preparation, so neither a selected nor an unselected
omission can block space or equipment in the baseline.

The chosen entries become requests with their original duration,
preferred start, window, attendee count, and required equipment. Jobs
are ordered by ID regardless of selection order. The materializer sees
only active entries and selected rows; the verified plan must account
for every selected row before they can become reservations. Unselected
rows are carried separately and reunited in the next snapshot with any
new omissions. The shift accounts for the current solve only. The
version 7 and snapshot wire formats are unchanged.

The planning CLI takes a version 8 template and the separate version 1
snapshot. It checks both partitions, then decodes the shared calendar using
only the active rows. A version 8 template may say `"closures": []`, but
it must still supply the field and at least one retry ID. The ordinary
version 7 path still requires a nonempty closure list. Version 5 reports separate incident displacements,
explicit retries, and the untouched deferred queue. Exhausted searches
emit no plan. Existing version 4 verifiers and snapshot writers cannot
accept these reports. The retry verifier and snapshot writer reconstruct
the exact job and retained-allocation partitions from the same inputs,
including the untouched deferred IDs. They reject duplicate, missing,
or misclassified IDs, mismatched claims, and uncertified results without
rerunning search. The typed materializer independently checks feasibility
and recomputes shift before promoting placements to reservations. The
snapshot's status reflects the entire deferred queue; the report's status
reflects only the attempted jobs. Effort counters and omission explanations
are not used as evidence of feasibility or optimality.

### Saving snapshots without overwriting inputs

Both apply commands validate the saved proposal before doing any
filesystem writes. They share a single snapshot output path. The Pyret
encoder supplies the same version 1 JSON and status for stdout or file
mode. The native adapter stages a complete, owner-only file
in the destination directory, then links it into the requested filename.
Linking rejects an existing directory entry, including a dangling symlink,
so simultaneous writers cannot both replace the same name. Validation
and output failures use the existing JSON error channel and exit 2.
Output requires a filesystem that supports hard links and does not
promise persistence through power loss. Other commands keep their existing
output behavior.
