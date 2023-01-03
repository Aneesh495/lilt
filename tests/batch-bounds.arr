import file("../src/repair.arr") as repair
import file("../src/rooms.arr") as rooms
import file("../src/batch.arr") as batch

fun job(id :: String, stop :: Number, duration :: Number, preferred :: Number,
    equipment :: List<String>) -> batch.Request:
  batch.request(id, rooms.meeting(repair.span(0, stop), duration, preferred, 10, equipment))
end

fun rooms-at(block :: Number) -> List<rooms.Room>:
  [list: rooms.venue("Alpha", 20, [list: "projector"], [list: repair.span(block, block + 1)]),
    rooms.venue("Beta", 10, empty, empty)]
end

fun compare-catalogue(block :: Number) -> Boolean:
  catalog = rooms-at(block)
  range(0, 5).all(lam(preferred):
    range(1, 5).all(lam(duration):
      range(0, 5).all(lam(other):
        requests = [list: job("C", 5, 1, other, empty),
          job("B", 5, 2, other, [list: "projector"]),
          job("A", 5, duration, preferred, empty)]
        reference = batch.plan(requests, catalog, 100000)
        batch.is-solved(reference) and
          (batch.plan-pruned(requests, catalog.reverse(), 100000) == reference) and
          (batch.plan-pruned(requests.reverse(), catalog, 100000) == reference)
      end)
    end)
  end)
end

check "all 500 small schedules match the exhaustive planner, both input orders":
  compare-catalogue(0) is true
  compare-catalogue(1) is true
  compare-catalogue(2) is true
  compare-catalogue(3) is true
  compare-catalogue(4) is true
end

ids = [list: "A", "B", "C", "D", "E", "F", "G", "H"]
eight-jobs = ids.map(lam(id): job(id, 1, 1, 0, empty) end)
eight-rooms = ids.map(lam(id): rooms.venue(id, 10, empty, empty) end)
eight-placements = ids.map(lam(id): batch.scheduled(id, id, 0, 1) end)

check "certification can succeed even when the reference leaf preflight refuses":
  batch.plan(eight-jobs, eight-rooms, 100000) is batch.search-limit
  batch.plan-pruned(eight-jobs, eight-rooms.reverse(), 100) is
    batch.solved(eight-placements, empty, 0)
  batch.plan-pruned(eight-jobs, eight-rooms, 9) is batch.search-limit
  batch.plan-pruned(empty, empty, 1) is batch.solved(empty, empty, 0)
  batch.plan-pruned([list: job("A", 1, 1, 0, empty)], empty, 1) is batch.search-limit
  batch.plan-pruned([list: job("A", 1, 1, 0, empty)], empty, 2) is
    batch.solved(empty, [list: "A"], 0)
end

first-job = job("A", 1, 1, 0, empty)
check "validation precedes search":
  batch.plan-pruned(empty, empty, 0) is
    batch.invalid-batch("search limit must be between 1 and 100000")
  batch.plan-pruned(link(first-job, eight-jobs), eight-rooms, 100) is
    batch.invalid-batch("batch supports at most 8 requests and 8 rooms")
  batch.plan-pruned([list: first-job, first-job], eight-rooms, 100) is
    batch.invalid-batch("duplicate request ID: A")
end
