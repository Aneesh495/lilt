provide: check-capacity end
provide-types *

import file("capacity.arr") as capacity
import file("batch.arr") as batch
import file("rooms.arr") as rooms
import file("verify.arr") as verify

# Independent verifier: event deltas sorted by time, release before acquire.
# Unlike the search predicate it never evaluates per-candidate overlap sets.
data Delta:
  | delta(at :: Number, units :: Number)
end

fun intervals(id :: String, placed :: List<batch.Placement>,
    jobs :: List<capacity.PoolRequest>, bookings :: List<capacity.Held>) -> List<Delta>:
  fixed = bookings.filter(lam(item :: capacity.Held): item.pool-id == id end).foldl(
    lam(item :: capacity.Held, acc :: List<Delta>):
      link(delta(item.blocked.start, item.units), link(delta(item.blocked.stop, 0 - item.units), acc))
    end, empty)
  placed.foldl(lam(item :: batch.Placement, acc :: List<Delta>):
    units = capacity.units-for(id, capacity.demands-for(item.request-id, jobs))
    if units == 0: acc
    else: link(delta(item.start, units), link(delta(item.stop, 0 - units), acc))
    end
  end, fixed)
end

fun sweep(events :: List<Delta>, used :: Number, limit :: Number) -> Boolean:
  cases (List) events:
    | empty => used == 0
    | link(item, remaining) =>
      next = used + item.units
      (next >= 0) and (next <= limit) and sweep(remaining, next, limit)
  end
end

fun pool-check(pools :: List<capacity.Pool>, placed :: List<batch.Placement>,
    jobs :: List<capacity.PoolRequest>, bookings :: List<capacity.Held>) -> Option<String>:
  cases (List) pools:
    | empty => none
    | link(pool, rest) =>
      ordered = intervals(pool.id, placed, jobs, bookings).sort-by(
        lam(a :: Delta, b :: Delta):
          (a.at < b.at) or ((a.at == b.at) and (a.units < b.units))
        end,
        lam(a :: Delta, b :: Delta): (a.at == b.at) and (a.units == b.units) end)
      if sweep(ordered, 0, pool.units): pool-check(rest, placed, jobs, bookings)
      else: some("pool capacity exceeded: " + pool.id)
      end
  end
end

fun check-capacity(plan :: batch.Plan, jobs :: List<capacity.PoolRequest>,
    catalogue :: List<rooms.Room>, equipment-bookings :: List<batch.ResourceBooking>,
    pools :: List<capacity.Pool>, bookings :: List<capacity.Held>) -> verify.Verification:
  cases (Option) capacity.invalid-pools(jobs, pools, bookings):
    | some(reason) => verify.failed("invalid schedule: " + reason)
    | none =>
      base = jobs.map(lam(item :: capacity.PoolRequest): item.base end)
      cases (verify.Verification) verify.check-feasible(plan, base, catalogue, equipment-bookings):
        | failed(reason) => verify.failed(reason)
        | feasible(count, shift) =>
          cases (batch.Plan) plan:
            | solved(placed, _, _) =>
              cases (Option) pool-check(pools, placed, jobs, bookings):
                | some(reason) => verify.failed(reason)
                | none => verify.feasible(count, shift)
              end
            | else => verify.failed("there is no completed capacity plan")
          end
      end
  end
end
