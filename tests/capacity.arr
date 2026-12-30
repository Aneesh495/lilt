import file("../src/capacity.arr") as capacity
import file("../src/batch.arr") as batch
import file("../src/rooms.arr") as rooms
import file("../src/repair.arr") as repair
import file("../src/verify.arr") as verify
import file("../src/capacity-verify.arr") as independent

catalog = [list: rooms.venue("Alpha", 20, [list: "a"], empty),
  rooms.venue("Beta", 20, [list: "b"], empty),
  rooms.venue("Gamma", 20, [list: "c"], empty)]
pools = [list: capacity.pool("kits", 2)]

fun job(id :: String, feature :: String, start :: Number, stop :: Number,
    duration :: Number, preferred :: Number, units :: Number) -> capacity.PoolRequest:
  capacity.pool-request(batch.resource-request(batch.request(id,
      rooms.meeting(repair.span(start, stop), duration, preferred, 4, [list: feature])), empty),
    [list: capacity.demand("kits", units)])
end

a = job("A", "a", 0, 1, 1, 0, 1)
b = job("B", "b", 0, 1, 1, 0, 1)
c = job("C", "c", 0, 1, 1, 0, 1)
pa = batch.scheduled("A", "Alpha", 0, 1)
pb = batch.scheduled("B", "Beta", 0, 1)
pc-later = batch.scheduled("C", "Gamma", 1, 2)

check "cumulative capacity differs from pairwise exclusivity":
  capacity.plan-capacity([list: a, b, c], catalog, empty, pools, empty, 1000) is
    batch.solved([list: pa, pb], [list: "C"], 0)
  capacity.plan-capacity([list: c, b, a], catalog.reverse(), empty, pools, empty, 1000) is
    batch.solved([list: pa, pb], [list: "C"], 0)
  capacity.plan-capacity([list: a, b, job("C", "c", 0, 2, 1, 0, 1)], catalog,
    empty, pools, empty, 1000) is batch.solved([list: pa, pb, pc-later], empty, 1)
  capacity.plan-capacity([list: a, b], catalog, empty, pools, empty, 1) is batch.search-limit
end

check "held reservations consume units but touching boundaries do not":
  held-one = [list: capacity.held("H", "kits", repair.span(0, 1), 1)]
  capacity.plan-capacity([list: a, b], catalog, empty, pools, held-one, 1000) is
    batch.solved([list: pa], [list: "B"], 0)
  capacity.plan-capacity([list: a, b], catalog, empty, pools,
    [list: capacity.held("H", "kits", repair.span(-1, 0), 2)], 1000) is
    batch.solved([list: pa, pb], empty, 0)
  capacity.plan-capacity([list: a, b], catalog, empty, pools,
    [list: capacity.held("H1", "kits", repair.span(0, 2), 1),
      capacity.held("H2", "kits", repair.span(1, 3), 2)], 1000) is
    batch.invalid-batch("held bookings exceed pool capacity: kits")
end

check "existing exclusive equipment and separate pools remain independent":
  mixed-a = capacity.pool-request(batch.resource-request(a.base.base, [list: "screen-kit"]), a.demands)
  mixed-b = capacity.pool-request(batch.resource-request(b.base.base, [list: "screen-kit"]), b.demands)
  capacity.plan-capacity([list: mixed-a, mixed-b], catalog, empty, pools, empty, 1000) is
    batch.solved([list: pa], [list: "B"], 0)
  capacity.plan-capacity([list: mixed-a, b], catalog,
    [list: batch.resource-booking("screen-kit", repair.span(0, 1))], pools, empty, 1000) is
    batch.solved([list: pb], [list: "A"], 0)
  other = capacity.pool-request(c.base, [list: capacity.demand("tripods", 3)])
  capacity.plan-capacity([list: a, b, other], catalog, empty,
    [list: capacity.pool("kits", 2), capacity.pool("tripods", 3)], empty, 1000) is
    batch.solved([list: pa, pb, batch.scheduled("C", "Gamma", 0, 1)], empty, 0)
end

check "validate pools and fixed bookings before any certification":
  capacity.plan-capacity([list: a], catalog, empty, empty, empty, 1000) is
    batch.invalid-batch("unknown pool for A: kits")
  capacity.plan-capacity([list: a], catalog, empty,
    [list: capacity.pool("kits", 2), capacity.pool("kits", 1)], empty, 1000) is
    batch.invalid-batch("duplicate pool ID: kits")
  capacity.plan-capacity([list: a], catalog, empty,
    [list: capacity.pool("kits", 0)], empty, 1000) is batch.invalid-batch("invalid pool capacity: kits")
  capacity.plan-capacity([list: job("A", "a", 0, 1, 1, 0, 3)], catalog, empty,
    pools, empty, 1000) is batch.invalid-batch("invalid pool demand for A: kits")
  capacity.plan-capacity([list: capacity.pool-request(a.base, [list: capacity.demand("kits", 1),
      capacity.demand("kits", 1)])], catalog, empty, pools, empty, 1000) is
    batch.invalid-batch("duplicate pool demand for A: kits")
  capacity.plan-capacity(empty, catalog, empty, pools,
    [list: capacity.held("H", "kits", repair.span(1, 1), 1)], 1000) is
    batch.invalid-batch("invalid held interval: H")
end

# Independent minute-index oracle for small integral windows. This does not
# use production event boundaries or production usage-at.
fun minute-fits(start :: Number, stop :: Number, extra :: Number, limit :: Number,
    existing :: List<capacity.Usage>) -> Boolean:
  range(start, stop).all(lam(minute):
    total = existing.filter(lam(item :: capacity.Usage):
        (item.start <= minute) and (minute < item.stop)
      end).foldl(lam(item :: capacity.Usage, sum :: Number): sum + item.units end, 0)
    (total + extra) <= limit
  end)
end

fun boundary-control(a-start :: Number, b-start :: Number, units :: Number) -> Boolean:
  used = [list: capacity.usage(a-start, a-start + 2, 1),
    capacity.usage(b-start, b-start + 1, 2)]
  range(0, 4).all(lam(start):
    capacity.fits-pool(start, start + 2, units, 3, used) ==
      minute-fits(start, start + 2, units, 3, used)
  end)
end

check "128 event-boundary comparisons match the independent minute index":
  range(0, 4).all(lam(x):
    range(0, 4).all(lam(y):
      range(1, 3).all(lam(units): boundary-control(x, y, units) end)
    end)
  end) is true
end

# Verify the entire pruned search against a distinct minute-by-minute
# collision predicate and exhaustive enumeration of the same room options.
fun oracle-units(id :: String, jobs :: List<capacity.PoolRequest>) -> Number:
  cases (List) jobs:
    | empty => 0
    | link(item, rest) =>
      if item.base.base.id == id:
        cases (List) item.demands:
          | empty => 0
          | link(demand, _) => demand.units
        end
      else: oracle-units(id, rest)
      end
  end
end

fun independent-plan(jobs :: List<capacity.PoolRequest>, limit :: Number,
    fixed :: List<capacity.Usage>) -> batch.Plan:
  options = batch.ordered-choices(jobs.map(lam(item :: capacity.PoolRequest): item.base.base end), catalog)
  batch.solve-exhaustive(options, 100000,
    lam(candidate :: batch.Placement, placed :: List<batch.Placement>):
      existing = placed.foldl(lam(item :: batch.Placement, acc :: List<capacity.Usage>):
        chosen = oracle-units(item.request-id, jobs)
        link(capacity.usage(item.start, item.stop, chosen), acc)
      end, fixed)
      batch.collides(candidate, placed) or
        not(minute-fits(candidate.start, candidate.stop, oracle-units(candidate.request-id, jobs), limit, existing))
    end)
end

fun schedule-control(demand-c :: Number, held-start :: Number, preferred :: Number) -> Boolean:
  jobs = [list: job("A", "a", 0, 3, 2, 0, 1), job("B", "b", 0, 3, 1, 1, 1),
    job("C", "c", 0, 3, 1, preferred, demand-c)]
  fixed = [list: capacity.held("H", "kits", repair.span(held-start, held-start + 1), 1)]
  reference = independent-plan(jobs, 2, [list: capacity.usage(held-start, held-start + 1, 1)])
  batch.is-solved(reference) and
    (capacity.plan-capacity(jobs, catalog, empty, pools, fixed, 10000) == reference) and
    (capacity.plan-capacity(jobs.reverse(), catalog.reverse(), empty, pools, fixed, 10000) == reference)
end

check "18 full schedules agree with independent exhaustive search":
  range(1, 3).all(lam(units):
    range(0, 3).all(lam(held-start):
      range(0, 3).all(lam(preferred): schedule-control(units, held-start, preferred) end)
    end)
  end) is true
end

check "independent capacity verifier rejects three-way overflow and allows adjacent stops":
  independent.check-capacity(batch.solved([list: pa, pb], [list: "C"], 0),
    [list: a, b, c], catalog, empty, pools, empty) is verify.feasible(2, 0)
  independent.check-capacity(batch.solved([list: pa, pb, batch.scheduled("C", "Gamma", 0, 1)], empty, 0),
    [list: a, b, c], catalog, empty, pools, empty) is verify.failed("pool capacity exceeded: kits")
  independent.check-capacity(batch.solved([list: pa, pb, pc-later], empty, 1),
    [list: a, b, job("C", "c", 0, 2, 1, 0, 1)], catalog, empty, pools, empty) is verify.feasible(3, 1)
  independent.check-capacity(batch.solved([list: pa, pb], empty, 0),
    [list: a, b], catalog, empty, pools,
    [list: capacity.held("H", "kits", repair.span(-1, 0), 2)]) is verify.feasible(2, 0)
  independent.check-capacity(batch.solved([list: pa, pb], empty, 0),
    [list: a, b], catalog, empty, pools,
    [list: capacity.held("H", "kits", repair.span(0, 1), 1)]) is verify.failed("pool capacity exceeded: kits")
end

# Force the adaptive sweep with simultaneous starts/stops, partially
# clipped intervals and repeated timestamps; compare to both independent
# minute occupancy and the literal event-start implementation.
fun sweep-control(offset :: Number, start :: Number, duration :: Number, limit :: Number) -> Boolean:
  existing = range(0, 12).map(lam(i):
    capacity.usage(i - offset, (i - offset) + 3, 1)
  end)
  expected = minute-fits(start, start + duration, 1, limit, existing)
  (capacity.fits-pool(start, start + duration, 1, limit, existing) == expected) and
    (capacity.fits-pool(start, start + duration, 1, limit, existing.reverse()) == expected) and
    (capacity.fits-pool-direct(start, start + duration, 1, limit, existing) == expected)
end

check "adaptive timestamp sweep matches 288 independent minute and literal controls":
  range(0, 8).all(lam(offset):
    range(0, 4).all(lam(start):
      range(1, 4).all(lam(duration):
        range(3, 6).all(lam(limit): sweep-control(offset, start, duration, limit) end)
      end)
    end)
  end) is true
  touching = range(0, 12).map(lam(i): capacity.usage(i, i + 1, 1) end)
  capacity.fits-pool(0, 12, 1, 2, touching) is true
  capacity.fits-pool(0, 12, 1, 1, touching) is false
  capacity.interior-events(0, 12, touching).length() is 22
end

check "fixed calendar sweep matches literal minute occupancy in both orders":
  range(0, 6).all(lam(offset):
    range(1, 8).all(lam(limit):
      used = range(0, 32).map(lam(i):
        capacity.usage(i - offset, (i - offset) + 3, 1 + (if i < 16: 0 else: 1 end))
      end)
      expected = minute-fits(0 - offset, 34 - offset, 0, limit, used)
      (capacity.fixed-fits(used, limit) == expected) and
        (capacity.fixed-fits(used.reverse(), limit) == expected)
    end)
  end) is true
  touching = range(0, 64).map(lam(i): capacity.usage(i, i + 1, 2) end)
  capacity.fixed-fits(touching, 2) is true
  capacity.fixed-fits(touching, 1) is false
end
