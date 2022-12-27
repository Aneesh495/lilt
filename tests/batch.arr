import file("../src/repair.arr") as repair
import file("../src/rooms.arr") as rooms
import file("../src/batch.arr") as batch

alpha = rooms.venue("Alpha", 20, [list: "projector"], empty)
beta = rooms.venue("Beta", 20, empty, empty)
both = [list: alpha, beta]
fun job(id :: String, start :: Number, stop :: Number, duration :: Number,
    preferred :: Number, equipment :: List<String>) -> batch.Request:
  batch.request(id, rooms.meeting(repair.span(start, stop), duration, preferred, 10, equipment))
end

flexible = job("A-flexible", 0, 10, 10, 0, empty)
fixed = job("B-fixed", 0, 10, 10, 0, [list: "projector"])
later = job("C-later", 10, 20, 10, 10, [list: "projector"])
shiftable = job("A-flexible", 0, 20, 10, 0, [list: "projector"])
joint = batch.solved([list: batch.scheduled("A-flexible", "Beta", 0, 10),
  batch.scheduled("B-fixed", "Alpha", 0, 10)], empty, 0)

check "joint choices beat an independently optimal first assignment":
  rooms.allocate(flexible.need, both) is rooms.assigned("Alpha", 0)
  batch.plan([list: flexible, fixed], both, 6) is joint
  batch.plan([list: fixed, flexible], both.reverse(), 6) is joint
  batch.plan([list: shiftable, fixed], [list: alpha], 30) is
    batch.solved([list: batch.scheduled("A-flexible", "Alpha", 10, 20),
      batch.scheduled("B-fixed", "Alpha", 0, 10)], empty, 10)
  batch.plan([list: fixed, later], [list: alpha], 4) is
    batch.solved([list: batch.scheduled("B-fixed", "Alpha", 0, 10),
      batch.scheduled("C-later", "Alpha", 10, 20)], empty, 0)
  batch.plan([list: flexible, fixed], [list: alpha], 4) is
    batch.solved([list: batch.scheduled("A-flexible", "Alpha", 0, 10)],
      [list: "B-fixed"], 0)
end

check "budget, capacity, and invalid requests are distinct":
  batch.plan([list: flexible, fixed], both, 5) is batch.search-limit
  batch.plan([list: fixed], [list: beta], 1) is batch.solved(empty, [list: "B-fixed"], 0)
  batch.plan([list: fixed], [list: rooms.venue("Booked", 20, [list: "projector"],
    [list: repair.span(2, 3)])], 2) is batch.solved(empty, [list: "B-fixed"], 0)
  batch.plan([list: fixed, fixed], both, 100) is batch.invalid-batch("duplicate request ID: B-fixed")
  batch.plan([list: fixed], [list: alpha, alpha], 100) is batch.invalid-batch("duplicate room ID: Alpha")
  batch.plan(empty, empty, 1) is batch.solved(empty, empty, 0)
  batch.plan(empty, empty, 0) is batch.invalid-batch("search limit must be between 1 and 100000")
end

check "total shift wins before the deterministic start and room ordering":
  nearer = job("Nearer", 0, 10, 4, 5, empty)
  batch.plan([list: nearer], both, 15) is
    batch.solved([list: batch.scheduled("Nearer", "Alpha", 5, 9)], empty, 0)
  split = rooms.venue("Only", 30, empty, [list: repair.span(5, 6)])
  tied = job("Tied", 0, 10, 1, 5, empty)
  batch.plan([list: tied], [list: split], 10) is
    batch.solved([list: batch.scheduled("Tied", "Only", 4, 5)], empty, 1)
  too-many = batch.request("Too many", rooms.meeting(repair.span(0, 10), 4, 0, 21, empty))
  batch.plan([list: too-many], both, 1) is batch.solved(empty, [list: "Too many"], 0)
end
