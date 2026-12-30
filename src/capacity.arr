provide *
provide-types *

import file("batch.arr") as batch
import file("rooms.arr") as rooms
import file("repair.arr") as repair

# A pool is a count of interchangeable units rather than one named item.
# The existing exclusive-resource requests remain independent constraints.
data Pool:
  | pool(id :: String, units :: Number)
end

data Demand:
  | demand(pool-id :: String, units :: Number)
end

data PoolRequest:
  | pool-request(base :: batch.ResourceRequest, demands :: List<Demand>)
end

data Held:
  | held(id :: String, pool-id :: String, blocked :: repair.Interval, units :: Number)
end

data Usage:
  | usage(start :: Number, stop :: Number, units :: Number)
end

fun capacity-of(id :: String, pools :: List<Pool>) -> Number:
  cases (List) pools:
    | empty => 0
    | link(item, rest) =>
      if item.id == id: item.units
      else: capacity-of(id, rest)
      end
  end
end

fun pool-error(pools :: List<Pool>, seen :: List<String>) -> Option<String>:
  cases (List) pools:
    | empty => none
    | link(item, rest) =>
      if string-length(item.id) == 0: some("pool ID must not be empty")
      else if seen.member(item.id): some("duplicate pool ID: " + item.id)
      else if not(rooms.positive-integer(item.units)): some("invalid pool capacity: " + item.id)
      else: pool-error(rest, link(item.id, seen))
      end
  end
end

fun demand-error(id :: String, demands :: List<Demand>, pools :: List<Pool>,
    seen :: List<String>) -> Option<String>:
  cases (List) demands:
    | empty => none
    | link(item, rest) =>
      available = capacity-of(item.pool-id, pools)
      if available == 0: some("unknown pool for " + id + ": " + item.pool-id)
      else if seen.member(item.pool-id): some("duplicate pool demand for " + id + ": " + item.pool-id)
      else if not(rooms.positive-integer(item.units)) or (item.units > available):
        some("invalid pool demand for " + id + ": " + item.pool-id)
      else: demand-error(id, rest, pools, link(item.pool-id, seen))
      end
  end
end

fun request-error(jobs :: List<PoolRequest>, pools :: List<Pool>) -> Option<String>:
  cases (List) jobs:
    | empty => none
    | link(item, rest) =>
      id = item.base.base.id
      if item.demands.length() > 8: some("at most 8 pool demands: " + id)
      else:
        cases (Option) demand-error(id, item.demands, pools, empty):
          | some(reason) => some(reason)
          | none => request-error(rest, pools)
        end
      end
  end
end

fun held-error(bookings :: List<Held>, pools :: List<Pool>,
    seen :: List<String>) -> Option<String>:
  cases (List) bookings:
    | empty => none
    | link(item, rest) =>
      available = capacity-of(item.pool-id, pools)
      if string-length(item.id) == 0: some("held booking ID must not be empty")
      else if seen.member(item.id): some("duplicate held booking: " + item.id)
      else if available == 0: some("unknown held pool: " + item.pool-id)
      else if not(repair.valid-span(item.blocked)): some("invalid held interval: " + item.id)
      else if not(rooms.positive-integer(item.units)) or (item.units > available):
        some("invalid held demand: " + item.id)
      else: held-error(rest, pools, link(item.id, seen))
      end
  end
end

fun use-at(at :: Number, usages :: List<Usage>) -> Number:
  usages.foldl(lam(item :: Usage, total :: Number):
    if (item.start <= at) and (at < item.stop): total + item.units
    else: total
    end
  end, 0)
end

fun held-uses(id :: String, bookings :: List<Held>) -> List<Usage>:
  bookings.filter(lam(item :: Held): item.pool-id == id end).map(lam(item :: Held):
    usage(item.blocked.start, item.blocked.stop, item.units)
  end)
end

# Retain the no-allocation direct check for the small cohorts common in
# branch-and-bound search. Larger positive-usage cohorts are swept once.
fun fits-pool-direct(start :: Number, stop :: Number, units :: Number,
    capacity :: Number, usages :: List<Usage>) -> Boolean:
  ((use-at(start, usages) + units) <= capacity) and
    usages.all(lam(item :: Usage):
      if (start < item.start) and (item.start < stop):
        (use-at(item.start, usages) + units) <= capacity
      else: true
      end
    end)
end

data CapacityEvent:
  | capacity-event(at :: Number, delta :: Number)
end

fun interior-events(start :: Number, stop :: Number, usages :: List<Usage>) -> List<CapacityEvent>:
  events = usages.foldl(lam(item :: Usage, found :: List<CapacityEvent>):
    with-start = if (start < item.start) and (item.start < stop):
      link(capacity-event(item.start, item.units), found)
    else: found
    end
    if (start < item.stop) and (item.stop < stop):
      link(capacity-event(item.stop, 0 - item.units), with-start)
    else: with-start
    end
  end, empty)
  events.sort-by(lam(a :: CapacityEvent, b :: CapacityEvent): a.at < b.at end,
    lam(a :: CapacityEvent, b :: CapacityEvent): a.at == b.at end)
end

# Apply the net delta at a timestamp before testing occupancy. At a
# shared boundary, ending and starting bookings are simultaneous.
fun sweep-fits(events :: List<CapacityEvent>, at :: Number, current :: Number,
    delta :: Number, limit :: Number) -> Boolean:
  cases (List) events:
    | empty => (current + delta) <= limit
    | link(event, rest) =>
      if event.at == at:
        sweep-fits(rest, at, current, delta + event.delta, limit)
      else if (current + delta) > limit: false
      else: sweep-fits(rest, event.at, current + delta, event.delta, limit)
      end
  end
end

fun fits-pool(start :: Number, stop :: Number, units :: Number,
    capacity :: Number, usages :: List<Usage>) -> Boolean:
  if (usages.length() <= 8) or (stop <= start) or
      not(usages.all(lam(item :: Usage): (item.units > 0) and (item.start < item.stop) end)):
    fits-pool-direct(start, stop, units, capacity, usages)
  else:
    initial = use-at(start, usages) + units
    (initial <= capacity) and
      sweep-fits(interior-events(start, stop, usages), start, initial, 0, capacity)
  end
end

# Validate a positive fixed calendar in one event sweep. Its entire
# occupancy changes only at entry boundaries; no need to rescan all
# reservations for every start. Small and invalid direct inputs retain
# the literal path.
fun fixed-fits(usages :: List<Usage>, limit :: Number) -> Boolean:
  if (usages.length() <= 8) or
      not(usages.all(lam(item :: Usage): (item.units > 0) and (item.start < item.stop) end)):
    not(usages.any(lam(entry :: Usage): use-at(entry.start, usages) > limit end))
  else:
    cases (List) usages:
      | empty => true
      | link(first, _) =>
        start = usages.foldl(lam(item :: Usage, earlier :: Number):
          num-min(earlier, item.start)
        end, first.start)
        stop = usages.foldl(lam(item :: Usage, later :: Number):
          num-max(later, item.stop)
        end, first.stop)
        fits-pool(start, stop, 0, limit, usages)
    end
  end
end

fun fixed-error(pools :: List<Pool>, bookings :: List<Held>) -> Option<String>:
  cases (List) pools:
    | empty => none
    | link(item, rest) =>
      fixed = held-uses(item.id, bookings)
      if not(fixed-fits(fixed, item.units)):
        some("held bookings exceed pool capacity: " + item.id)
      else: fixed-error(rest, bookings)
      end
  end
end

fun demands-for(id :: String, jobs :: List<PoolRequest>) -> List<Demand>:
  cases (List) jobs:
    | empty => empty
    | link(item, rest) =>
      if item.base.base.id == id: item.demands
      else: demands-for(id, rest)
      end
  end
end

fun units-for(id :: String, demands :: List<Demand>) -> Number:
  cases (List) demands:
    | empty => 0
    | link(item, rest) =>
      if item.pool-id == id: item.units
      else: units-for(id, rest)
      end
  end
end

fun pool-uses(id :: String, placed :: List<batch.Placement>,
    jobs :: List<PoolRequest>, bookings :: List<Held>) -> List<Usage>:
  placed.foldl(lam(item :: batch.Placement, acc :: List<Usage>):
    units = units-for(id, demands-for(item.request-id, jobs))
    if units > 0: link(usage(item.start, item.stop, units), acc)
    else: acc
    end
  end, held-uses(id, bookings))
end

fun pool-conflict(jobs :: List<PoolRequest>, pools :: List<Pool>,
    bookings :: List<Held>) -> batch.Conflict:
  lam(candidate :: batch.Placement, placed :: List<batch.Placement>):
    demands-for(candidate.request-id, jobs).any(lam(item :: Demand):
      not(fits-pool(candidate.start, candidate.stop, item.units,
        capacity-of(item.pool-id, pools), pool-uses(item.pool-id, placed, jobs, bookings)))
    end)
  end
end

fun invalid-pools(jobs :: List<PoolRequest>, pools :: List<Pool>,
    bookings :: List<Held>) -> Option<String>:
  if pools.length() > 8: some("at most 8 capacity pools")
  else if bookings.length() > 64: some("at most 64 held pool bookings")
  else:
    cases (Option) pool-error(pools, empty):
      | some(reason) => some(reason)
      | none =>
        cases (Option) request-error(jobs, pools):
          | some(reason) => some(reason)
          | none =>
            cases (Option) held-error(bookings, pools, empty):
              | some(reason) => some(reason)
              | none => fixed-error(pools, bookings)
            end
        end
    end
  end
end

fun plan-capacity-report(jobs :: List<PoolRequest>, catalog :: List<rooms.Room>,
    exclusive-bookings :: List<batch.ResourceBooking>, pools :: List<Pool>,
    bookings :: List<Held>, limit :: Number) -> batch.SearchReport:
  cases (Option) invalid-pools(jobs, pools, bookings):
    | some(reason) => batch.rejected(reason)
    | none =>
      base = jobs.map(lam(item :: PoolRequest): item.base end)
      pooled = pool-conflict(jobs, pools, bookings)
      batch.with-resources(base, catalog, exclusive-bookings, limit, "state limit", batch.rejected,
        lam(_before, options, budget, exclusive):
          # Fixed reservations can safely remove options before search.
          available = options.map(lam(choice :: batch.Choices):
            batch.choices(choice.id, choice.preferred,
              choice.options.filter(lam(candidate :: batch.Placement):
                not(pooled(candidate, empty))
              end))
          end)
          batch.solve-pruned(available, budget,
            lam(candidate :: batch.Placement, placed :: List<batch.Placement>):
              exclusive(candidate, placed) or pooled(candidate, placed)
            end)
        end)
  end
end

fun plan-capacity(jobs :: List<PoolRequest>, catalog :: List<rooms.Room>,
    exclusive-bookings :: List<batch.ResourceBooking>, pools :: List<Pool>,
    bookings :: List<Held>, limit :: Number) -> batch.Plan:
  batch.report-plan(plan-capacity-report(jobs, catalog, exclusive-bookings, pools, bookings, limit))
end

fun sorted-demands(demands :: List<Demand>) -> List<Demand>:
  demands.sort-by(lam(a :: Demand, b :: Demand): a.pool-id < b.pool-id end,
    lam(a :: Demand, b :: Demand): a.pool-id == b.pool-id end)
end
