provide *
provide-types *

import file("repair.arr") as repair
import file("rooms.arr") as rooms

data Request:
  | request(id :: String, need :: rooms.Meeting)
end

# Each named resource is one portable item, distinct from fixed room equipment.
data ResourceRequest:
  | resource-request(base :: Request, resources :: List<String>)
end

# An external reservation is fixed, not another request the optimizer can move.
data ResourceBooking:
  | resource-booking(id :: String, blocked :: repair.Interval)
end

data OmissionReason:
  | no-room-time
  | fixed-equipment-booking
  | not-selected
end

data Omission:
  | omission(request-id :: String, reason :: OmissionReason)
end

data Placement:
  | scheduled(request-id :: String, room-id :: String, start :: Number, stop :: Number)
end

data Plan:
  | solved(placements :: List<Placement>, unplaced :: List<String>, total-shift :: Number)
  | search-limit
  | invalid-batch(reason :: String)
end

data Choices:
  | choices(id :: String, preferred :: Number, options :: List<Placement>)
end

type Conflict = (Placement, List<Placement> -> Boolean)

data Best:
  | best(placed :: List<Placement>, dropped :: List<String>, count :: Number, shift :: Number)
end

fun request-error(requests :: List<Request>, seen :: List<String>) -> Option<String>:
  cases (List) requests:
    | empty => none
    | link(job, rest) =>
      if string-length(job.id) == 0: some("request ID must not be empty")
      else if seen.member(job.id): some("duplicate request ID: " + job.id)
      else if not(rooms.positive-integer(job.need.attendees)):
        some("invalid attendees: " + job.id)
      else:
        cases (Option) repair.input-error(job.need.window, job.need.duration,
            job.need.preferred, empty):
          | some(reason) => some(job.id + ": " + reason)
          | none => request-error(rest, link(job.id, seen))
        end
      end
  end
end

fun compatible(job :: Request, room :: rooms.Room) -> Boolean:
  (job.need.attendees <= room.seats) and
    is-empty(rooms.missing-features(job.need.equipment, room.equipment))
end

fun enumerate-room(job :: Request, room :: rooms.Room, minute :: Number,
    acc :: List<Placement>) -> List<Placement>:
  stop = minute + job.need.duration
  if stop > job.need.window.stop: acc
  else if repair.fits(minute, stop, room.blocked):
    enumerate-room(job, room, minute + 1,
      link(scheduled(job.id, room.id, minute, stop), acc))
  else: enumerate-room(job, room, minute + 1, acc)
  end
end

fun alternatives(job :: Request, catalog :: List<rooms.Room>) -> Choices:
  all = catalog.foldl(lam(room :: rooms.Room, acc :: List<Placement>):
    if compatible(job, room): enumerate-room(job, room, job.need.window.start, acc)
    else: acc
    end
  end, empty)
  choices(job.id, job.need.preferred,
    all.sort-by(lam(a :: Placement, b :: Placement):
      (a.start < b.start) or ((a.start == b.start) and (a.room-id < b.room-id))
    end, lam(a :: Placement, b :: Placement):
      (a.start == b.start) and (a.room-id == b.room-id)
    end))
end

fun collides(candidate :: Placement, placed :: List<Placement>) -> Boolean:
  placed.any(lam(item :: Placement):
    (candidate.room-id == item.room-id) and
      repair.overlaps(candidate.start, candidate.stop, repair.span(item.start, item.stop))
  end)
end

# Number of unrestricted leaf choices is an upper bound, including skip.
# Preflight keeps an unfinished search distinct from a certified result.
fun within-limit(pending :: List<Choices>, leaves :: Number,
    limit :: Number) -> Boolean:
  if leaves > limit: false
  else:
    cases (List) pending:
      | empty => true
      | link(job, rest) => within-limit(rest, leaves * (job.options.length() + 1), limit)
    end
  end
end

fun improve(current :: Best, incumbent :: Best) -> Best:
  if (current.count > incumbent.count) or
      ((current.count == incumbent.count) and (current.shift < incumbent.shift)):
    current
  else: incumbent
  end
end

fun explore-with(pending :: List<Choices>, current :: Best, incumbent :: Best,
    conflicts :: Conflict) -> Best:
  cases (List) pending:
    | empty => improve(current, incumbent)
    | link(job, rest) =>
      slot-best = job.options.foldl(lam(option :: Placement, found :: Best):
        if conflicts(option, current.placed): found
        else:
          explore-with(rest, best(link(option, current.placed), current.dropped,
            current.count + 1, current.shift + num-abs(option.start - job.preferred)),
            found, conflicts)
        end
      end, incumbent)
      explore-with(rest, best(current.placed, link(job.id, current.dropped),
        current.count, current.shift), slot-best, conflicts)
  end
end

fun batch-error(requests :: List<Request>, catalog :: List<rooms.Room>, limit :: Number,
    limit-label :: String) -> Option<String>:
  if not(rooms.positive-integer(limit)) or (limit > 100000):
    some(limit-label + " must be between 1 and 100000")
  else if (requests.length() > 8) or (catalog.length() > 8):
    some("batch supports at most 8 requests and 8 rooms")
  else:
    cases (Option) request-error(requests, empty):
      | some(reason) => some(reason)
      | none => rooms.catalog-error(catalog, empty)
    end
  end
end

fun ordered-choices(requests :: List<Request>, catalog :: List<rooms.Room>) -> List<Choices>:
  sorted = requests.sort-by(lam(a :: Request, b :: Request): a.id < b.id end,
    lam(a :: Request, b :: Request): a.id == b.id end)
  sorted.map(lam(job :: Request): alternatives(job, catalog) end)
end

fun empty-branch() -> Best:
  best(empty, empty, 0, 0)
end

fun no-incumbent() -> Best:
  best(empty, empty, -1, 0)
end

fun as-plan(found :: Best) -> Plan:
  solved(found.placed.reverse(), found.dropped.reverse(), found.shift)
end

fun plan(requests :: List<Request>, catalog :: List<rooms.Room>, limit :: Number) -> Plan:
  cases (Option) batch-error(requests, catalog, limit, "search limit"):
    | some(reason) => invalid-batch(reason)
    | none =>
      solve-exhaustive(ordered-choices(requests, catalog), limit, collides)
  end
end

fun solve-exhaustive(pending :: List<Choices>, limit :: Number, conflicts :: Conflict) -> Plan:
  if within-limit(pending, 1, limit):
    as-plan(explore-with(pending, empty-branch(), no-incumbent(), conflicts))
  else: search-limit
  end
end

data SearchEffort:
  | search-effort(visited :: Number, pruned :: Number)
end

data SearchReport:
  | certified(result :: Plan, effort :: SearchEffort)
  | uncertified(effort :: SearchEffort)
  | rejected(reason :: String)
end

data NodeResult:
  | proof(last-best :: Best, fuel :: Number, pruned :: Number)
  | exhausted(pruned :: Number)
end

fun visit-with(pending :: List<Choices>, current :: Best, incoming :: NodeResult,
    conflicts :: Conflict) -> NodeResult:
  cases (NodeResult) incoming:
    | exhausted(_) => incoming
    | proof(incumbent, fuel, pruned) =>
      upper-count = current.count + pending.length()
      if fuel == 0: exhausted(pruned)
      # Movement only increases, and later equal-score plans cannot improve
      # on the first canonical winner. Earlier branches always run first.
      else if (upper-count < incumbent.count) or
          ((upper-count == incumbent.count) and (current.shift >= incumbent.shift)):
        proof(incumbent, fuel - 1, pruned + 1)
      else:
        cases (List) pending:
          | empty => proof(improve(current, incumbent), fuel - 1, pruned)
          | link(job, rest) =>
            slots = visit-options(job, job.options, rest, current,
              proof(incumbent, fuel - 1, pruned), conflicts)
            visit-with(rest, best(current.placed, link(job.id, current.dropped),
              current.count, current.shift), slots, conflicts)
        end
      end
  end
end

fun visit-options(job :: Choices, options :: List<Placement>, rest :: List<Choices>,
    current :: Best, incoming :: NodeResult, conflicts :: Conflict) -> NodeResult:
  cases (NodeResult) incoming:
    | exhausted(_) => incoming
    | proof(_, _, _) =>
      cases (List) options:
        | empty => incoming
        | link(option, later) =>
          if conflicts(option, current.placed):
            visit-options(job, later, rest, current, incoming, conflicts)
          else:
            next = visit-with(rest, best(link(option, current.placed), current.dropped,
              current.count + 1, current.shift + num-abs(option.start - job.preferred)),
              incoming, conflicts)
            visit-options(job, later, rest, current, next, conflicts)
          end
      end
  end
end

# Node limit includes root, leaves and pruned states. Candidate enumeration
# and collision checks are not counted. A partial proof never exposes a plan.
fun plan-pruned-report(requests :: List<Request>, catalog :: List<rooms.Room>,
    limit :: Number) -> SearchReport:
  cases (Option) batch-error(requests, catalog, limit, "state limit"):
    | some(reason) => rejected(reason)
    | none => solve-pruned(ordered-choices(requests, catalog), limit, collides)
  end
end

fun solve-pruned(pending :: List<Choices>, limit :: Number, conflicts :: Conflict) -> SearchReport:
  cases (NodeResult) visit-with(pending, empty-branch(), proof(no-incumbent(), limit, 0),
      conflicts):
    | proof(found, remaining, pruned) =>
      certified(as-plan(found), search-effort(limit - remaining, pruned))
    | exhausted(pruned) => uncertified(search-effort(limit, pruned))
  end
end

fun report-plan(report :: SearchReport) -> Plan:
  cases (SearchReport) report:
    | certified(result, _) => result
    | uncertified(_) => search-limit
    | rejected(reason) => invalid-batch(reason)
  end
end

fun plan-pruned(requests :: List<Request>, catalog :: List<rooms.Room>, limit :: Number) -> Plan:
  report-plan(plan-pruned-report(requests, catalog, limit))
end

fun claim-error(id :: String, resources :: List<String>, seen :: List<String>) -> Option<String>:
  cases (List) resources:
    | empty => none
    | link(resource, remaining) =>
      if string-length(resource) == 0: some("empty resource ID: " + id)
      else if seen.member(resource): some("duplicate resource ID for " + id + ": " + resource)
      else: claim-error(id, remaining, link(resource, seen))
      end
  end
end

fun resource-error(jobs :: List<ResourceRequest>) -> Option<String>:
  cases (List) jobs:
    | empty => none
    | link(job, remaining) =>
      if job.resources.length() > 8: some("at most 8 resource claims: " + job.base.id)
      else:
        cases (Option) claim-error(job.base.id, job.resources, empty):
          | some(reason) => some(reason)
          | none => resource-error(remaining)
        end
      end
  end
end

fun claims-for(id :: String, jobs :: List<ResourceRequest>) -> List<String>:
  cases (List) jobs:
    | empty => empty
    | link(job, remaining) =>
      if id == job.base.id: job.resources
      else: claims-for(id, remaining)
      end
  end
end

fun resource-conflict(jobs :: List<ResourceRequest>) -> Conflict:
  lam(candidate :: Placement, placed :: List<Placement>):
    requested = claims-for(candidate.request-id, jobs)
    if is-empty(requested): collides(candidate, placed)
    else:
      placed.any(lam(item :: Placement):
        overlap = repair.overlaps(candidate.start, candidate.stop,
          repair.span(item.start, item.stop))
        if not(overlap): false
        else if candidate.room-id == item.room-id: true
        else:
          held = claims-for(item.request-id, jobs)
          requested.any(lam(id :: String): held.member(id) end)
        end
      end)
    end
  end
end

fun existing-booking-error(bookings :: List<ResourceBooking>) -> Option<String>:
  cases (List) bookings:
    | empty => none
    | link(item, rest) =>
      if string-length(item.id) == 0: some("existing equipment booking ID must not be empty")
      else if not(repair.valid-span(item.blocked)):
        some("invalid existing equipment booking: " + item.id)
      else: existing-booking-error(rest)
      end
  end
end

fun available-choices(pending :: List<Choices>, jobs :: List<ResourceRequest>,
    bookings :: List<ResourceBooking>) -> List<Choices>:
  if is-empty(bookings): pending
  else:
    pending.map(lam(choice :: Choices):
        requested = claims-for(choice.id, jobs)
        if is-empty(requested): choice
        else:
          relevant = bookings.filter(lam(item :: ResourceBooking): requested.member(item.id) end)
          feasible = choice.options.filter(lam(candidate :: Placement):
              not(relevant.any(lam(item :: ResourceBooking):
                    repair.overlaps(candidate.start, candidate.stop, item.blocked)
                  end))
            end)
          choices(choice.id, choice.preferred, feasible)
        end
      end)
  end
end

# Validate once, independent of whether callers request a plain plan or diagnostics.
fun with-resources<a>(jobs :: List<ResourceRequest>, catalog :: List<rooms.Room>,
    bookings :: List<ResourceBooking>, limit :: Number, limit-label :: String, invalid :: (String -> a),
    solve :: (List<Choices>, List<Choices>, Number, Conflict -> a)) -> a:
  requests = jobs.map(lam(job :: ResourceRequest): job.base end)
  cases (Option) batch-error(requests, catalog, limit, limit-label):
    | some(reason) => invalid(reason)
    | none =>
      cases (Option) resource-error(jobs):
        | some(reason) => invalid(reason)
        | none =>
          if bookings.length() > 64: invalid("at most 64 existing equipment bookings")
          else:
            cases (Option) existing-booking-error(bookings):
              | some(reason) => invalid(reason)
              | none =>
                room-options = ordered-choices(requests, catalog)
                options = available-choices(room-options, jobs, bookings)
                solve(room-options, options, limit, resource-conflict(jobs))
            end
          end
      end
  end
end

fun plan-resources-reference(jobs :: List<ResourceRequest>, catalog :: List<rooms.Room>,
    limit :: Number) -> Plan:
  with-resources(jobs, catalog, empty, limit, "search limit", invalid-batch,
    lam(before, options, budget, conflicts): solve-exhaustive(options, budget, conflicts) end)
end

fun plan-resources-report(jobs :: List<ResourceRequest>, catalog :: List<rooms.Room>,
    limit :: Number) -> SearchReport:
  plan-resources-with-bookings(jobs, catalog, empty, limit)
end

# External blocks cut room/time options before certification. They consume
# no search states and can only tighten the optimistic bound.
fun plan-resources-with-bookings(jobs :: List<ResourceRequest>, catalog :: List<rooms.Room>,
    bookings :: List<ResourceBooking>, limit :: Number) -> SearchReport:
  with-resources(jobs, catalog, bookings, limit, "state limit", rejected,
    lam(before, options, budget, conflicts): solve-pruned(options, budget, conflicts) end)
end

fun plan-resources(jobs :: List<ResourceRequest>, catalog :: List<rooms.Room>,
    limit :: Number) -> Plan:
  report-plan(plan-resources-report(jobs, catalog, limit))
end


data ExplainedPlan:
  | explained-plan(report :: SearchReport, omissions :: List<Omission>)
end

# An omission describes the selected certified plan, not all possible optima.
# Before/after lists come from the same validation and enumeration as search.
fun classify-omissions(unplaced :: List<String>, before :: List<Choices>,
    after :: List<Choices>) -> List<Omission>:
  before.filter(lam(job :: Choices): unplaced.member(job.id) end).map(lam(job :: Choices):
      if is-empty(job.options): omission(job.id, no-room-time)
      else if after.any(lam(candidate :: Choices):
          (candidate.id == job.id) and not(is-empty(candidate.options))
        end): omission(job.id, not-selected)
      else: omission(job.id, fixed-equipment-booking)
      end
    end)
end

fun explain-resource-plan(jobs :: List<ResourceRequest>, catalog :: List<rooms.Room>,
    bookings :: List<ResourceBooking>, limit :: Number) -> ExplainedPlan:
  with-resources(jobs, catalog, bookings, limit, "state limit",
    lam(reason): explained-plan(rejected(reason), empty) end,
    lam(before, options, budget, conflicts):
      report = solve-pruned(options, budget, conflicts)
      details = cases (SearchReport) report:
        | certified(solution, _effort) =>
          cases (Plan) solution:
            | solved(_placements, unplaced, _shift) => classify-omissions(unplaced, before, options)
            | else => empty
          end
        | else => empty
      end
      explained-plan(report, details)
    end)
end
