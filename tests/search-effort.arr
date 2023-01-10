import file("../src/repair.arr") as repair
import file("../src/rooms.arr") as rooms
import file("../src/batch.arr") as batch
import file("../src/input.arr") as input
import either as E

fun job(id :: String) -> batch.Request:
  batch.request(id, rooms.meeting(repair.span(0, 1), 1, 0, 10, empty))
end

fun room(id :: String) -> rooms.Room:
  rooms.venue(id, 10, empty, empty)
end

jobs = [list: job("A")]
catalog = [list: room("Beta"), room("Alpha")]
winner = batch.solved([list: batch.scheduled("A", "Alpha", 0, 1)], empty, 0)

check "budget includes root and bound rejections, but not a failed entry":
  batch.plan-pruned-report(jobs, catalog, 1) is
    batch.uncertified(batch.search-effort(1, 0))
  batch.plan-pruned-report(jobs, catalog, 2) is
    batch.uncertified(batch.search-effort(2, 0))
  batch.plan-pruned-report(jobs, catalog, 3) is
    batch.uncertified(batch.search-effort(3, 1))
  batch.plan-pruned-report(jobs, catalog, 4) is
    batch.certified(winner, batch.search-effort(4, 2))
  batch.plan-pruned-report(jobs, catalog.reverse(), 100) is
    batch.certified(winner, batch.search-effort(4, 2))
  batch.plan-pruned(jobs, catalog, 3) is batch.search-limit
  batch.plan-pruned(jobs, catalog, 4) is winner
end

check "validated empty and impossible cases still have search effort":
  batch.plan-pruned-report(empty, empty, 1) is
    batch.certified(batch.solved(empty, empty, 0), batch.search-effort(1, 0))
  batch.plan-pruned-report(jobs, empty, 2) is
    batch.certified(batch.solved(empty, [list: "A"], 0), batch.search-effort(2, 0))
  batch.plan-pruned-report(jobs, catalog, 0) is
    batch.rejected("state limit must be between 1 and 100000")
  batch.plan-pruned-report([list: job("A"), job("A")], catalog, 4) is
    batch.rejected("duplicate request ID: A")
end

ids = [list: "A", "B", "C", "D", "E", "F", "G", "H"]
eight-jobs = ids.map(job)
eight-rooms = ids.map(room)
eight-plan = batch.solved(
  ids.map(lam(id): batch.scheduled(id, id, 0, 1) end), empty, 0)

check "collision scans do not inflate search effort":
  batch.plan-pruned-report(eight-jobs, eight-rooms, 44) is
    batch.uncertified(batch.search-effort(44, 35))
  batch.plan-pruned-report(eight-jobs, eight-rooms, 45) is
    batch.certified(eight-plan, batch.search-effort(45, 36))
  batch.plan-pruned-report(eight-jobs.reverse(), eight-rooms.reverse(), 100) is
    batch.certified(eight-plan, batch.search-effort(45, 36))
end

check "the shipped JSON example agrees with the typed fixture":
  cases (E.Either) input.load-pruned-batch("examples/large-joint-repair.json"):
    | left(problem) => raise(problem)
    | right(spec) =>
      batch.plan-pruned-report(spec.requests, spec.catalogue, spec.search-limit)
  end is batch.certified(eight-plan, batch.search-effort(45, 36))
end
