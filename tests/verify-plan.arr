import file("../src/repair.arr") as repair
import file("../src/rooms.arr") as rooms
import file("../src/batch.arr") as batch
import file("../src/verify.arr") as verify

alder = rooms.venue("Alder", 12, [list: "screen"], [list: repair.span(4, 5)])
birch = rooms.venue("Birch", 12, [list: "screen"], empty)
small = rooms.venue("Small", 3, [list: "screen"], empty)
bare = rooms.venue("Bare", 12, empty, empty)
venues = [list: alder, birch, small, bare]
fun request(id :: String, preferred :: Number, resources :: List<String>) -> batch.ResourceRequest:
  batch.resource-request(batch.request(id,
      rooms.meeting(repair.span(0, 8), 2, preferred, 5, [list: "screen"])), resources)
end
a = request("A", 0, [list: "camera"])
b = request("B", 0, [list: "camera"])
c = request("C", 0, [list: "tripod"])
claims = [list: a, b, c]
outside = [list: batch.resource-booking("camera", repair.span(2, 3))]
fun review(placements :: List<batch.Placement>, unplaced :: List<String>,
    shift :: Number) -> verify.Verification:
  verify.check-feasible(batch.solved(placements, unplaced, shift), claims, venues, outside)
end
a0 = batch.scheduled("A", "Alder", 0, 2)
b3 = batch.scheduled("B", "Birch", 3, 5)
c0 = batch.scheduled("C", "Birch", 0, 2)

check "feasible plans, including partial non-optima, can be independently checked":
  review([list: a0, b3, c0], empty, 3) is verify.feasible(3, 3)
  review([list: c0, b3, a0], empty, 3) is verify.feasible(3, 3)
  review([list: a0], [list: "B", "C"], 0) is verify.feasible(1, 0)
  review(empty, [list: "A", "B", "C"], 0) is verify.feasible(0, 0)
  verify.check-feasible(batch.solved(empty, empty, 0), empty, empty, empty) is verify.feasible(0, 0)
  actual = batch.report-plan(batch.plan-resources-with-bookings(claims, venues, outside, 1500))
  verify.check-feasible(actual, claims, venues, outside) is verify.feasible(3, 3)
end

check "the result accounts for every request exactly once":
  review([list: a0], [list: "B"], 0) is verify.failed("missing request: C")
  review([list: a0], [list: "B", "B", "C"], 0) is verify.failed("duplicate request: B")
  review([list: a0], [list: "A", "B", "C"], 0) is verify.failed("duplicate request: A")
  review([list: a0, a0], [list: "B", "C"], 0) is verify.failed("duplicate request: A")
  review(empty, [list: "A", "B", "C", "D"], 0) is verify.failed("unknown request: D")
  review([list: batch.scheduled("D", "Alder", 0, 2)], [list: "A", "B", "C"], 0) is
    verify.failed("unknown request: D")
  review([list: a0, b3, c0], empty, 2) is verify.failed("reported shift does not match placements")
end

check "each placement must be sensible by itself":
  review([list: batch.scheduled("A", "?", 0, 2)], [list: "B", "C"], 0) is
    verify.failed("unknown room for A: ?")
  review([list: batch.scheduled("A", "Small", 0, 2)], [list: "B", "C"], 0) is
    verify.failed("room too small for A: Small")
  review([list: batch.scheduled("A", "Bare", 0, 2)], [list: "B", "C"], 0) is
    verify.failed("room equipment missing for A: Bare")
  review([list: batch.scheduled("A", "Alder", 1/2, 5/2)], [list: "B", "C"], 0) is
    verify.failed("invalid interval for A")
  review([list: batch.scheduled("A", "Alder", 0, 3)], [list: "B", "C"], 0) is
    verify.failed("wrong duration for A")
  review([list: batch.scheduled("A", "Alder", -1, 1)], [list: "B", "C"], 1) is
    verify.failed("outside window for A")
  review([list: batch.scheduled("A", "Alder", 4, 6)], [list: "B", "C"], 4) is
    verify.failed("fixed room booking conflicts with A")
  review([list: batch.scheduled("A", "Alder", 1, 3)], [list: "B", "C"], 1) is
    verify.failed("fixed equipment booking conflicts with A")
  review([list: batch.scheduled("C", "Alder", 5, 7)], [list: "A", "B"], 5) is verify.feasible(1, 5)
end

check "simultaneous placements may share neither rooms nor equipment":
  review([list: a0, batch.scheduled("C", "Alder", 0, 2)], [list: "B"], 0) is
    verify.failed("room overlap for C with A")
  review([list: a0, batch.scheduled("B", "Birch", 0, 2)], [list: "C"], 0) is
    verify.failed("equipment overlap for B with A")
  review([list: a0, batch.scheduled("C", "Alder", 2, 4)], [list: "B"], 2) is verify.feasible(2, 2)
  verify.check-feasible(batch.solved([list: a0, batch.scheduled("B", "Birch", 2, 4)],
      [list: "C"], 2), claims, venues, empty) is verify.feasible(2, 2)
end

check "an invalid source or an unfinished result is not a feasible artifact":
  verify.check-feasible(batch.search-limit, claims, venues, outside) is
    verify.failed("there is no completed plan to check")
  verify.check-feasible(batch.invalid-batch("bad input"), claims, venues, outside) is
    verify.failed("there is no completed plan to check")
  verify.check-feasible(batch.solved(empty, [list: "A"], 0), [list: a, a], venues, outside) is
    verify.failed("invalid schedule: duplicate request ID: A")
  verify.check-feasible(batch.solved(empty, empty, 0), empty, [list: alder, alder], outside) is
    verify.failed("invalid schedule: duplicate room ID: Alder")
  verify.check-feasible(batch.solved(empty, empty, 0), empty, empty,
      [list: batch.resource-booking("camera", repair.span(2, 2))]) is
    verify.failed("invalid schedule: invalid existing equipment booking: camera")
end
