# Lilt

Lilt repairs a room timetable after closures without rebooking everyone.
It keeps unaffected meetings fixed, finds replacement slots for displaced
meetings, and keeps unplaced meetings available for an explicit retry.
It runs locally and never talks to a calendar service.

## Quickstart: repair, verify, and reopen

From a checkout with Node.js 24 and npm:

```sh
npm ci --ignore-scripts
npm run demo -- "recovery run"
```

Use a new output directory each time. The demo compiles the Pyret CLI,
then runs two incidents with bundled fixtures. No credentials or live
calendar data are needed.

- The first closure moves the workshop to Birch after its shared camera
  becomes available. The talks `talk` and `second-talk` stay deferred.
- After the room reopens, an explicit retry restores `talk` in Alder at
  10:05. The unselected `second-talk` stays deferred.
- The input files and earlier snapshots are never overwritten. Each
  report is checked against its input before the demo saves the results.

Open `recovery run/03-first-snapshot.json` and
`recovery run/06-final-snapshot.json` to compare the timetables. The
directory also holds each incident input and the two saved reports. The
first report is partial; the retry report is complete for the selected
requests, which does not mean the entire backlog is empty.

For a smaller example, `sh tools/verify-workshop.sh` moves a single
workshop from 10:00 to 10:05 and runs its regression checks. The lockfile
pins the Pyret compiler and its dependencies, and install skips npm
lifecycle scripts. If the pinned compiler is installed outside the
checkout, set `PYRET_NPM_DIR` to its package directory.

## Verify the checkout

After installing the locked dependencies, run `npm test`. It builds
one CLI artifact and uses it for the file-based scenarios and the
two-incident recovery demo, then type-checks and runs the Pyret suites.
It stops at the first failure and prints the suite name. Each CLI suite
uses independent temporary fixtures.

For a focused run, use `npm test -- cli` or `npm test -- typed`.
The individual scripts below still run independently; CLI scripts build
their own artifact when called on their own.

The [verification workflow](.github/workflows/verify.yml) runs both groups
independently for pull requests and pushes to `main`. Each job uses the
Node version in [.node-version](.node-version), installs the locked
dependencies without lifecycle scripts, and runs the same command as
a local checkout. The CLI group includes the two-incident recovery demo.

See [the architecture](docs/architecture.md) for the repair pipeline and
[the design](DESIGN.md) for interval boundaries and the search objective.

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
is exposed through both the CLI and the Pyret API in `src/input.arr`.

## Run the CLI

After installing the pinned compiler above, build once and pass a JSON file:

```sh
sh tools/build-cli.sh lilt.jarr
sh tools/run-cli.sh lilt.jarr plan examples/venue-change.json
```

The CLI resolves the schedule relative to the directory where you invoke
it, even if the compiled program is elsewhere. It accepts local regular
files and never changes the file or makes a booking.

| Exit | Meaning |
| --- | --- |
| 0 | Assigned a room, or displayed help |
| 2 | Invalid arguments, unreadable input, or invalid schedule (stderr) |
| 3 | Valid schedule, but no compatible opening (stdout) |

Use `sh tools/verify-cli.sh` to build the program and exercise actual file
paths, exit codes and streams from a directory outside the checkout.


## Repair a batch of meetings

```sh
sh tools/run-cli.sh lilt.jarr plan-batch examples/joint-repair.json
```

Both requests ask for minutes 0 through 10. The projector meeting stays in
Alpha and the flexible meeting goes to Beta. The exact solver places as
many requests as possible, then minimizes total movement. A partial batch
prints its assignments and unplaced requests and exits 3. If the search
bound is too low to certify an optimum, the tool prints no plan and exits 4.

`plan-batch` accepts version 2; `plan` still accepts version 1. Use
`sh tools/verify-batch-cli.sh` to test the actual command and
`sh tools/verify-batch.sh` to test the planner directly.

For a larger batch, opt in to the branch-and-bound planner:

```sh
sh tools/run-cli.sh lilt.jarr plan-batch-pruned examples/large-joint-repair.json
```

This version 3 example assigns eight simultaneous meetings to eight rooms
within a budget of 100 visited states. The version 2 reference planner
would decline the same problem because its conservative estimate exceeds
100,000 potential leaves. To use the new planner with an existing batch,
set `version` to 3 and replace `search_limit` with `state_limit` (an
integer from 1 through 100,000). Do not copy a budget expecting the same
meaning: version 2 counts estimated leaves, and version 3 counts visited
states, including the root and pruned states. The state limit is not a
wall-clock cap.

Both batch commands return 0 for a complete plan, 3 for a proved partial
plan, 4 when the optimum could not be certified within the budget (no
plan on stdout), and 2 for invalid input. They use the same output and
tie-breaking rules. Version 2 retains its original behavior.

For Pyret callers, the API is `batch.plan-pruned`. Run
`sh tools/verify-batch-pruned-cli.sh` for end-to-end CLI cases and
`sh tools/verify-batch-bounds.sh` to compare full plans against the
reference on 500 generated schedules in both input orders.

Pyret callers can use `batch.plan-pruned-report` to see visited and
pruned state counts. A certified result includes the plan. An exhausted
result includes only the counts, and validation errors include neither.
The bundled eight-room example certifies in 45 visited states, of which
36 are pruned. Run `sh tools/verify-search-effort.sh` to check those
counts and the exact budget boundary. The CLI output is unchanged.

### JSON reports for automation

```sh
sh tools/run-cli.sh lilt.jarr plan-batch-pruned --json examples/large-joint-repair.json
```

This explicit option accepts the same version 3 input and emits one
JSON object followed by a newline. The report's own `version` is 1;
it is independent of the input version.

| Exit | Report status | Stream | Fields beyond version and status |
| --- | --- | --- | --- |
| 0 | `complete` | stdout | `effort`, `plan` |
| 3 | `partial` | stdout | `effort`, `plan` |
| 4 | `uncertified` | stderr | `effort`, `reason` |
| 2 | `invalid` | stderr | `reason` |

Only a certified result writes to stdout. `effort` has integer
`visited` and `pruned` counters. `plan` has `placements`, `unplaced`
request IDs, and `total_shift_minutes`. Each placement has
`request_id`, `room_id`, `start_minute`, and `stop_minute`; the
interval includes its start and excludes its stop. A caller should keep
exit 3 distinct from exit 4: the former proves a best partial plan, the
latter means the search stopped without proving an optimum. Missing or extra arguments
produce the regular usage diagnostic, not a report.

Default text output and the version 1 and 2 commands are unchanged.
Run `sh tools/verify-batch-json-cli.sh` for stream, exit status,
canonical order, and identifier escaping checks.

### Shared portable equipment

Wrap each batch request in `batch.resource-request(request, ids)` and
call `batch.plan-resources(jobs, rooms, state-limit)`. Two meetings in
different rooms can run together unless both claim the same portable
item. A meeting may start exactly when another releases it. An empty
claim list adds no restriction; room capacity and fixed equipment
requirements still apply.

`batch.plan-resources-reference` provides the corresponding exhaustive
oracle with a preflight leaf limit. Use `sh tools/verify-batch-resources.sh`
for overlapping, adjacent, disjoint and generated comparison cases.
When an item is already booked outside this batch, Pyret callers can
pass fixed `batch.resource-booking(id, repair.span(start, stop))` records
to `batch.plan-resources-with-bookings(jobs, rooms, bookings, state-limit)`.
See [the design note](DESIGN.md#existing-portable-equipment-bookings)
and run `sh tools/verify-equipment-bookings.sh` for the API regression
suite.

The original commands remain room-only. For portable-equipment assignments
from a file, use the version 4 schema with `state_limit` and a required
`resources` array on each request (use an empty array for none):

```sh
sh tools/run-cli.sh lilt.jarr plan-batch-equipment --json examples/shared-equipment-repair.json
```

The example places a media booking in Alder at minute 0 and the
workshop in Birch at minute 30. They use the same kit but never overlap.
Input IDs are exact, case-sensitive strings. Each request can name up
to eight unique items. The JSON report uses its own version 2 and adds
a sorted `resources` array to every certified placement. It does not
claim that an unplaced request received any resources. Exit codes and
stream handling follow the table above. An exhausted search still
returns diagnostics only, with no tentative placements. Run
`sh tools/verify-batch-equipment-cli.sh` for end-to-end coverage.


To include equipment reservations made before this batch, use schedule
version 5 with an additional required `equipment_bookings` array.
Use `[]` when there are none. Each entry has the following shape:

```json
{"resource_id":"camera-kit","blocked":{"start":0,"stop":30}}
```

A booking blocks that exact, case-sensitive item in every room for
`[start, stop)`. Endpoints may touch, and overlapping bookings block
the union of their intervals. Up to 64 records are accepted. Malformed
records name the failing JSON field and produce no plan.

```sh
sh tools/run-cli.sh lilt.jarr plan-batch-equipment --json examples/booked-equipment-repair.json
```

Here an outside booking occupies the camera until minute 30, so the film
cannot be scheduled and the workshop starts at 30. The CLI emits a
certified partial plan (status 3). Report version 2 and version 4 input
behavior are unchanged. Run `sh tools/verify-equipment-bookings-cli.sh`
to exercise the file format and planner together.

Pyret callers can use `batch.explain-resource-plan` to tell whether an
unplaced request had no compatible room/time, lost all its slots to
existing equipment bookings, or was omitted from the selected optimal
batch. A failed or unfinished search never emits those reasons. Run
`sh tools/verify-unplaced-reasons.sh` for the typed API checks.

To include those reasons in a machine-readable report, opt in:

```sh
sh tools/run-cli.sh lilt.jarr plan-batch-equipment --explain-json examples/booked-equipment-repair.json
```

The flag accepts the same schedule files (versions 4 and 5). It emits
report version 3; the existing `--json` still emits version 2. A
certified report adds an `omissions` array in request-ID order:

```json
[{"request_id":"film","reason":"fixed-equipment-booking"}]
```

- `no-room-time`: no slot fits in any compatible room, even without
  external portable-equipment bookings.
- `fixed-equipment-booking`: compatible room/time slots existed, but
  every slot conflicts with at least one existing portable-equipment booking.
- `not-selected`: at least one slot was individually feasible, but this
  request was omitted from the chosen optimum. It may fit in another optimum.

The array is empty when every request fits and absent for invalid or
uncertified results. The plan, effort counters, exit codes and streams
otherwise match version 2. Run `sh tools/verify-explain-equipment-cli.sh`
for end-to-end coverage of both report versions.

### Independently check a plan

Pyret callers can pass a completed batch result and its original inputs
to `verify.check-feasible(plan, requests, rooms, equipment-bookings)`
from `src/verify.arr`. The checker does not call the planner. It returns
`feasible(placed-count, total-shift)` or `failed(reason)`.

It verifies that each request is placed or omitted exactly once, every
placement fits its time window and room requirements, and no two
overlapping placements use the same room or portable item. It checks
fixed bookings and recomputes the total shift from the preferred starts.
Intervals that only touch are not conflicts.

This is a feasibility check, not an optimality proof. A feasible partial
schedule can still leave out requests that could have fit. To check a
schedule produced by another tool, use that tool's placements and
omissions to construct a `batch.solved` result, then supply the original
inputs rather than any room or equipment claims from the output.

For saved equipment JSON reports from either output mode, use the same
original schedule as input. For example:

```sh
sh tools/run-cli.sh lilt.jarr plan-batch-equipment --json examples/booked-equipment-repair.json > result.json
# The planner can exit 3 and still write a feasible partial plan to stdout.
sh tools/run-cli.sh lilt.jarr verify-batch-equipment examples/booked-equipment-repair.json result.json
```

The verifier accepts schedule versions 4 and 5 and report versions 2 and
3. It exits 0 for a feasible complete **or partial** plan and prints the
independently counted placements and shift. Exit 2 means invalid input,
an infeasible plan, or a report without a plan. Reported resource names
must match the original request (order is irrelevant); constraints are
always checked against the original schedule. The checker does not
validate search counters, omission explanations, or optimality.

Run `sh tools/verify-plan.sh` for the typed checker and
`sh tools/verify-report-cli.sh` for end-to-end coverage. Existing planner
commands and output formats are unchanged.

### Start from a timetable

The typed `incident.prepare-room-closure` API takes an already allocated
timetable and one room closure. A booking includes its room, actual slot,
flexible replacement window, capacity needs, and equipment claims. Lilt
first checks the original schedule for conflicts. Only bookings that
intersect the closure in that room become repair requests; a meeting
ending at the closure start or starting at reopening stays put.

The returned input to the existing planner keeps all other meetings and
their portable equipment reserved. For example, an Alder workshop
booked for 10:05–10:25 is displaced by a 10:05–10:55 closure; the event
can move to Birch at 10:40 once another meeting releases the shared
camera. The briefing ending at 10:05 and cleanup starting at 10:55
do not move. Run `sh tools/verify-room-closure.sh` to replay the example.
For multiple incidents, the typed `incident.prepare-room-closures` entry
point takes a nonempty list of `room-closure(room-id, interval)` values. It
combines overlapping or touching closures in the same room, never across
rooms. A booking is displaced at most once; all untouched bookings and their
equipment claims stay fixed. Run `sh tools/verify-room-closures.sh` for
typed multi-room cases.

Use the same path from the command line:

```sh
sh tools/build-cli.sh lilt.jarr
sh tools/run-cli.sh lilt.jarr repair-room-closure examples/room-closure.json
```

This command reads one version 6 JSON file. It requires `closure`
(`room_id` and a `blocked` interval), `rooms`, `timetable`,
`equipment_bookings`, and `state_limit`. Each timetable entry has an
`id`, `room_id`, actual `slot`, flexible `window`, `attendees`,
installed `equipment` needs, and named portable `resources`. Both
intervals use integer minutes and `{"start": ..., "stop": ...}`.
A valid repair can use the original room after reopening.
The planner supports up to eight displaced meetings and eight rooms.
Fixed portable reservations, including the retained meetings' claims,
must fit the planner's 64-booking limit.

The version 4 report on stdout separates `retained` placements from
`displaced` IDs. Only displaced meetings appear in `plan` and
`omissions`; the total shift is measured from their original starts.
Lilt checks the resulting plan against both the original requirements
and the newly fixed reservations before returning it.

| Exit | Stream | Meaning |
| --- | --- | --- |
| 0 | stdout | All displaced meetings placed, or none were displaced. |
| 3 | stdout | An optimal partial repair, with omitted IDs and reasons. |
| 2 | stderr | Invalid input or failed feasibility checks; no plan. |
| 4 | stderr | State limit exhausted; no plan was certified. |

### Verify a saved room repair

Keep the original timetable and save a complete or partial room-closure
report. Verify the two files without running the search again:

```sh
sh tools/run-cli.sh lilt.jarr repair-room-closure examples/room-closure.json > room-repair.json
sh tools/run-cli.sh lilt.jarr verify-room-closure examples/room-closure.json room-repair.json
# Feasible: 1 rescheduled, 4 retained, total shift 35 minutes
```

The verifier takes the original version 6 timetable and a version 4
report. It checks the original timetable, derives the displaced IDs
from the closure, and compares retained IDs, rooms, intervals, and
portable resources with the original allocations. It then checks the
rescheduled and unplaced meetings and recalculates total shift. Row
order in the retained list does not affect the check.

A feasible complete or partial report exits 0; a bad input, inconsistent
partition, infeasible move, or uncertified report exits 2 and prints the
reason to stderr. Unlike the optimizer, this command does not establish
optimality or independently check effort counters or omission explanations.
A feasible move with a larger shift can still pass.

Existing commands and their wire versions are unchanged.
`verify-batch-equipment` is for batch reports.
Run `sh tools/verify-room-closure-cli.sh` for generation and
`sh tools/verify-saved-closure-cli.sh` for saved-report checks.

### Repair several simultaneous closures

Use `repair-room-closures` with a version 7 timetable. This version
replaces the singular `closure` field with a nonempty `closures` array.
Each entry has the same `room_id` and `blocked` fields as the single
closure. The other fields are unchanged. The whole request is rejected
if any closure is invalid or names an unknown room.

```sh
# The example has a feasible partial repair, so the planner exits 3.
sh tools/run-cli.sh lilt.jarr repair-room-closures examples/room-closures.json > joint-repair.json
sh tools/run-cli.sh lilt.jarr verify-room-closures examples/room-closures.json joint-repair.json
# Feasible: 1 rescheduled, 3 retained, total shift 35 minutes
```

In the example, closures in Alder overlap and touch; a separate closure
affects Birch. The workshop moves to Birch at 10:40 after the camera is
free, and Birch's fixed-time talk remains unplaced. Reordering closures
does not change the result. Both commands use the same version 4 report
and exit conventions as their single-closure counterparts. The plural
verifier uses the original version 7 timetable to recompute feasibility,
without search. The singular commands still require version 6.

Run `sh tools/verify-room-closures-cli.sh` for the file-based coverage.

### Turn a saved repair into a timetable

```sh
# Applying the partial example exits 3 and saves a usable snapshot.
sh tools/run-cli.sh lilt.jarr apply-room-closures \
  examples/room-closures.json joint-repair.json --output snapshot.json
```

Supply the original version 7 timetable and its saved version 4 report.
The command checks both against the current inputs without rerunning the
solver or modifying either file. Both output modes write a
`lilt-timetable-snapshot` version 1 JSON object: `timetable` contains active
bookings, `unplaced` contains original records for requests that still need a slot,
and `total_shift_minutes` is recalculated from the accepted placements.
Both lists are ordered by booking ID. A moved booking keeps its original
window, attendee count, and equipment requirements.

`--output FILE` saves a new file without overwriting any existing file,
directory, or symlink. Its parent directory must already exist. File mode
leaves stdout empty; omit the flag to stream the same JSON to stdout.
Do not redirect stdout onto an input file: the shell opens it before
Lilt can verify the input.

A complete snapshot exits 0; a usable partial snapshot exits 3. Invalid,
inconsistent, and uncertified reports exit 2 with a JSON reason on stderr
and no new snapshot. Output errors use the same exit and error stream.
This checks feasibility, not optimality, report authenticity, or
historical solver effort. Keep the original room catalogue
and outside equipment reservations for the next incident. Temporary
closures are not carried forward, and the snapshot is not itself a
version 7 incident request.

The typed entry point is `snapshot.apply-repair`.
Run `sh tools/verify-apply-repair.sh` for typed checks and
`sh tools/verify-apply-repair-cli.sh` for file-to-file checks.

### Reuse the timetable for a later incident

For a new incident, provide an updated calendar of rooms, outside equipment
reservations, and closures. This is the usual version 7 input without a
`timetable` key, because that comes from the saved snapshot.

```sh
sh tools/run-cli.sh lilt.jarr prepare-next-incident examples/next-incident.json snapshot.json > next.json
sh tools/run-cli.sh lilt.jarr repair-room-closures next.json > next-repair.json
sh tools/run-cli.sh lilt.jarr verify-room-closures next.json next-repair.json
```

Preparing an incident does not search or alter either input. It checks the
snapshot partition and validates the active timetable against the supplied
calendar. On success it writes a normal version 7 incident file. On invalid
input it exits 2 with a diagnostic, without writing any JSON to stdout.

In the example the workshop returns to reopened Alder, starts at 10:05,
and releases the camera exactly when the filming booking starts. The talk
that was previously unplaced stays out of the active timetable. Keep the
old snapshot if that talk still needs follow-up; preparing the next incident
does not automatically reschedule previously omitted requests. This command
checks the supplied schedule as data, not as proof of the snapshot's origin.

Run `sh tools/verify-next-incident-cli.sh` for both incident cycles.

### Retry named deferred meetings

Use a version 8 incident, without `timetable`, with a nonempty
`retry_ids` array naming rows from the snapshot's `unplaced` list.
Keep the `closures` field, but set it to `[]` to retry only those rows
when capacity returns without a new outage. All active bookings remain
fixed, and the catalogue and equipment holds still constrain the retry.
Ordinary version 7 incidents require at least one closure and do not
accept `retry_ids`.

```sh
sh tools/run-cli.sh lilt.jarr repair-room-closures-with-retries \
  examples/retry-incident.json snapshot.json > retry-report.json
```

In this example the deferred talk can use Alder at 10:05 while the workshop
moves to an earlier slot in Birch. The command checks placements against the
new calendars. It writes a version 5 report with separate `displaced`,
`retried`, and `deferred_not_selected` ID arrays. `plan.unplaced` lists
only jobs attempted in this search. Exit 0 means those jobs all fit, not that
the entire earlier backlog is gone. Exit 3 means some attempted jobs remain
unplaced, 2 rejects invalid inputs, and 4 means the search budget ran out
without a certified plan. Exits 2 and 4 report JSON on stderr; the two
input files are unchanged.

Verify and apply the saved report using the same two inputs. Use
`--output` to save the new snapshot without overwriting any existing
file, directory, or symlink. The destination's parent must already exist.

```sh
sh tools/run-cli.sh lilt.jarr verify-room-closures-with-retries \
  examples/retry-incident.json snapshot.json retry-report.json
sh tools/run-cli.sh lilt.jarr apply-room-closures-with-retries \
  examples/retry-incident.json snapshot.json retry-report.json --output retry-snapshot.json
```

Without `--output`, apply still writes JSON to standard output for
pipelines. Do not redirect that output onto an input file: the shell
opens it before Lilt can verify it. File mode leaves stdout empty and
uses the same exit codes, including 3 for a saved partial snapshot.

Neither command reruns the search. Both derive the original displacements
and the selected and unselected deferred IDs, verify every retained and
new placement, and recompute the shift. Verification exits 0 for a
feasible report even if it only placed some of the attempted jobs. Apply
writes a version 1 snapshot: it exits 0 if no meetings are deferred, or
3 if any remain, including previously deferred meetings you didn't select.
An invalid or uncertified report exits 2 without writing a new snapshot.
The verification checks feasibility and consistency, not optimality or
report authenticity. Use the retry-aware commands for version 5 reports;
the ordinary version 4 commands intentionally reject them.

The old room may no longer exist; the old slot guides the preferred start
but reserves nothing. For integrations, see `snapshot.prepare-retries`
and `snapshot.apply-retries`.

Run `sh tools/verify-retry-incident-cli.sh` for file-to-file checks and
`sh tools/verify-retry-repair.sh` for typed preparation and application.

### Replay a complete recovery

With the compiled CLI, run both incidents from a fresh output directory:

```sh
node tools/demo-room-recovery.cjs lilt.jarr ./recovery-demo
```

The first closure produces a verified partial timetable and defers two
meetings. The next incident asks for one retry: the talk returns to Alder
at 10:05, and the other meeting stays deferred. The second plan places
every requested meeting, so planning returns 0; applying it returns 3
because the timetable still has an untouched deferred meeting. Both
outcomes are expected, and the demo itself returns 0.

The output directory must not already exist. It gets the two incident
inputs, plans and snapshots after the full run succeeds. Compare
`03-first-snapshot.json` and `06-final-snapshot.json` to see what changed.
The bundled examples are not modified. To test the demo from an
independent working directory, run
`node tests/recovery-demo.cjs lilt.jarr`.

### Typed cumulative resource pools

The native `src/capacity.arr` API extends joint repair with explicitly
declared pools of interchangeable integer units, per-request demands, and
fixed held bookings. It preserves the room and exclusive-equipment
constraints of `batch.ResourceRequest`. For example, three simultaneous
one-unit demands cannot all fit a two-unit pool even if each pair fits.
The planner checks candidate starts and each overlapping usage start
under half-open intervals, not a minute-by-minute scan of occupancy.
Invalid declarations and fixed overcapacity are rejected before search.
The existing state limit continues to give an uncertified result rather
than a partial plan. This initial typed API is exercised against an
independent minute-index oracle and a bounded exhaustive joint planner.
The versioned JSON entry point will be added separately.

### Cumulative capacity across interchangeable resources (version 6)

Use `lilt plan-batch-capacity --json BATCH.json` and
`lilt verify-batch-capacity BATCH.json REPORT.json`. The v6 schedule includes
`pools` as `{id,units}`, `pool_bookings` as `{id,pool_id,blocked,units}`,
each request's `pool_demands` as `{pool_id,units}`, the existing explicit
exclusive `resources` and `equipment_bookings`, rooms and `state_limit`.
A completed or partial report lists both the named exclusive resources and
the exact declared capacity demands for each placement. Exhaustion is
uncertified, not a partial optimality claim. The verifier independently
checks the original request partition, rooms and exclusive bookings, shift,
and cumulative capacity using an event-delta sweep with releases before
acquires at equal endpoints. It establishes feasibility, not optimality.

### Native scheduling policy (priority and prior-placement stability)

The distinct typed `src/priority.arr` API supports tiers 0–3; it never
changes the existing count/shift CLI semantics. The lexicographic objective is
selected tier counts from 3 down to 0, then fewer changed previously placed
requests (an omitted request is a change), then absolute preference shift.
Exact ties retain the first canonical ID/time/room traversal. A state cap
exhaustion returns no purported optimum, and invalid prior request IDs or
spans are rejected. Prior room identifiers may represent now-unavailable rooms
and are used only as historical evidence, not extra resource reservations.

The independent checker verifies feasibility, named and pooled resources, and
recomputes each score component from source requests and actual placements.
It does not assert optimality of an arbitrary supplied plan. Typed examples
exercise exhaustive independent minute-index comparisons and the high-priority,
stability and omission cases. The next milestone exposes the distinct policy
through the versioned wire and CLI.

### Version 7 priority and incumbent-stability batch

The separate policy batch wire accepts all version 6 capacity fields plus a
required priority (integer 0 through 3) and a required previous field per
request. Previous is either null or an explicit object with request_id,
room_id, start and stop. The previous room may be unavailable in the current
catalogue, but the request identity and interval must be valid. These are
caller-declared policy tiers, not demographic categories.

Use `lilt plan-batch-policy --json BATCH.json` and
`lilt verify-batch-policy BATCH.json REPORT.json`. A complete or partial
report contains the selected counts by tier, changed_prior and total_shift
as its objective, actual placements with capacity demands, omissions, and
visited/pruned effort. The optimizer maximizes tier counts lexicographically,
then minimizes changed incumbents and total shift. An exhausted search
returns no certified plan or objective. Independent replay checks placement
feasibility and recomputes the objective from the original inputs; it does
not make an optimality claim from a supplied report. Policy batch version 7
is a distinct command schema, not the version 7 next-incident format.


### Robust planning across named disruption scenarios (version 8)

Use `lilt plan-batch-robust --json BATCH.json` for one common priority/stability
plan that fits **every** declared local scenario. Version 8 has the version 7
requests, rooms, pools, fixed reservations and state limit, plus a required
`scenarios` array (1–8). Each scenario has an ID and explicit arrays
`room_closures` (`room_id`, `blocked`), `equipment_holds`
(`resource_id`, `blocked`) and `pool_holds` (`id`, `pool_id`,
`blocked`, `units`). Empty arrays are valid. Holds are scenario-local, never
summed across mutually exclusive worlds. A partial common schedule may be
optimal even when every scenario separately allows a complete schedule.

Reports contain sorted scenario IDs, their count, the SHA-256 of the captured
UTF-8 schedule text, the bounded search effort, and (only if certified) the
common plan and objective. `lilt verify-batch-robust BATCH.json REPORT.json`
replays the supplied plan and objective against each scenario independently.
It rejects changed captured text, unmatched IDs/count and infeasible plans;
the hash is a reproducibility binding, not a signature. Replay checks
feasibility and score, not optimality. Exit 4 is uncertified, with no plan or
objective. Existing versions 1–7 are unchanged. The planner does not modify
actual calendars or forecast disruptions.

### Conditional multi-scenario repair receipts (version 9)

Use a version-9 schedule with the same explicit scenarios and limits as version 8:
`lilt plan-batch-recourse --json SCHEDULE.json` creates a conditional campaign,
then `lilt verify-batch-recourse SCHEDULE.json REPORT.json` independently replays
the original byte-bound schedule, common plan, and every canonical scenario plan.
The common baseline is optimized for robust feasibility and priority; each
scenario is optimized independently relative to that chosen baseline. The
receipt records moved, removed, and newly placed requests, each search's effort,
worst lexicographic score, maximum churn, and total visited states. It does not
claim a jointly optimized two-stage policy or prove search optimality on replay.
A certified campaign exits 0 even when an individual plan is partial; a
budget-exhausted campaign exits 4 without any certified common or world plan.
Invalid inputs or invalid replay exit 2. No external calendars are changed.

A committed representative campaign, `examples/recourse-campaign.json`, uses eight
requests (the current supported batch maximum), two differently equipped rooms,
five explicit scenarios, shared exclusive equipment, pooled capacity and fixed
room closures. It can be planned and independently replayed without any external
calendar or state. The integration suite compares the native common and
conditional world scores to a literal finite oracle over its four disjoint
windows, checks deterministic repeated output, and tests the exact shared effort
budget and one-state-short rejection. The component oracle relies on the fixture
separability, not a claim that arbitrary user schedules decompose.

### Common-optimum cohort (native API)

Joint recourse cannot choose a common baseline solely by the first canonical
optimal plan: several distinct baselines can share identical priority,
movement and shift scores while producing different conditional outcomes.
The native Pyret `robust.plan-robust-ties` API now returns every equally optimal
common plan in the original deterministic traversal order, with the common
score and one shared state-budget receipt. Its equality-aware branch bound
prunes only strictly inferior optimistic scores. Exhausting even one search
state before the complete proof returns `ties-unproved` without any partial
cohort. The existing v9 CLI and conditional recourse semantics are unchanged;
joint world optimization is exposed below as a separate native API. The
separately versioned CLI/receipt remains a subsequent milestone. The typed suite compares cohorts to complete independent literal
leaf enumeration, checks scenario-order invariance, and verifies budget
boundaries.

### Joint recourse (native API)

The Pyret `robust.plan-joint-recourse` API reuses the prepared scenario
constraints for every tied common optimal plan. Given a candidate common
baseline, each world's policy objective is independently maximized; among
equally scoring world plans it chooses minimum actual moved/removed/added
churn and then the original traversal order. This does not deliberately
remove otherwise optimal appointments in a nonbinding world. Among all
equal-common-score baselines it maximizes the worst world score, then
minimizes the maximum world churn, then retains the first canonical
baseline on an exact tie.

The joint result records the common optimum score, common search effort,
selected world's plans, a summary for each evaluated common candidate, and
the total visited states across the entire search. A single budget covers
common enumeration and every candidate's conditional world searches. If
even a later candidate runs out of fuel the complete optimization is
unproved: no incumbent or partial campaign is exposed as certified.
The native typed tests include an actual two-room closure fixture where
common baseline selection reduces maximum churn from two to one without
changing either the common score or worst-world score, and a mixed-duration
world tie where minimum churn differs from the original first optimum.
Version 9 CLI reports and independent replay retain existing semantics;
a distinct CLI receipt with independent campaign replay is still planned.

### Reproducible source distribution

From a Git checkout on Linux with the pinned Node version, npm, Python 3,
Git, gzip and tar, run `npm ci --ignore-scripts --no-audit --no-fund` and
`sh tools/verify-distribution.sh`. This creates two byte-identical tracked
source archives, checks every member's Git blob and permissions separately,
then installs the locked dependencies offline into a relocated extraction.
The separately compiled Pyret CLI must reproduce the source checkout's
version 9 recourse report byte for byte and replay its receipt. Foreign
source bytes are rejected. The source archive is not a prebuilt binary or a
claim of offline bootstrap without a populated npm cache. The distribution
job supplements, rather than replaces, the typed and CLI gates.
To create the tracked source archive, run
`sh tools/package-source.sh HEAD > lilt-source.tar.gz` from the checkout.

### Version 10: joint recourse command and replay

Use the same eight input fields as version 9, with `"version": 10`. The
joint command invokes the native Pyret tied-cohort solver; version 9 is
unchanged. The output adds `evaluated` with every evaluated common plan,
its worst conditional world score, maximum churn and world-search states.
The selected `common` record contains the common cohort's effort; every
selected world contains its own plan, score, churn and effort. Exhaustion
returns only an uncertified envelope, never a partial campaign.

```sh
sh tools/run-cli.sh lilt.jarr plan-batch-joint-recourse --json INPUT.json > joint-receipt.json
sh tools/run-cli.sh lilt.jarr verify-batch-joint-recourse INPUT.json joint-receipt.json
```

Keep the generated canonical receipt (the single trailing line break is
optional). Replay independently checks common feasibility/scores and selected
world constraints, churn and accounting, then re-executes the entire
bounded campaign and compares exact canonical receipt bytes. This rejects
altered source, missing/reordered candidates, changed scores and forged
counters even if an outer digest is recomputed. It is a deterministic
reproducibility check, **not** an independent generic proof of search
optimality. It does not transmit or book anything.


#### Independently enumerated version 10 campaign

The checked-in `examples/joint-recourse-campaign.json` has eight requests and
five scenarios. The literal JavaScript acceptance oracle enumerates all 3,600
placement vectors (460 common-feasible vectors), independently reconstructs
the four common policy optima, and then evaluates the conditional optima of
each baseline. The eligible common baselines yield maximum churn values
2, 3, 3 and 4. The native Pyret decision must select a maximum churn of 2,
with the same independently computed common and worst-world objectives.
The ordinary CLI gate validates every evaluated candidate, actual selected
world placements, exact and one-state-short budgets, and canonical receipt
replay. The distribution gate additionally compares source and separately
compiled detached v10 receipt bytes. This is an exhaustive independent
witness for this finite fixture, not a generic scalability or optimality
claim for every possible schedule.
