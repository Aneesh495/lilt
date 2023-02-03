import file("../src/repair.arr") as repair
import file("../src/rooms.arr") as rooms
import file("../src/batch.arr") as batch

venues = [list: rooms.venue("Alder", 12, [list: "screen"], empty),
  rooms.venue("Birch", 12, [list: "lab"], empty)]
fun job(id :: String, feature :: String, start :: Number, stop :: Number,
    resources :: List<String>) -> batch.ResourceRequest:
  batch.resource-request(batch.request(id,
    rooms.meeting(repair.span(start, stop), 1, start, 4, [list: feature])), resources)
end

a = job("A", "screen", 0, 1, [list: "tripod"])
b = job("B", "lab", 0, 1, [list: "tripod"])
c = job("C", "lab", 1, 2, [list: "camera"])
d = job("D", "whiteboard", 0, 1, empty)
e = job("E", "lab", 2, 3, [list: "camera"])
outside = [list: batch.resource-booking("camera", repair.span(1, 2))]
jobs = [list: e, c, a, d, b]

check "classifies each certified omission in deterministic request order":
  reviewed = batch.explain-resource-plan(jobs, venues, outside, 100)
  reviewed.omissions is [list:
    batch.omission("B", batch.not-selected),
    batch.omission("C", batch.fixed-equipment-booking),
    batch.omission("D", batch.no-room-time)]
  batch.report-plan(reviewed.report) is batch.solved([list:
    batch.scheduled("A", "Alder", 0, 1), batch.scheduled("E", "Birch", 2, 3)],
    [list: "B", "C", "D"], 0)
  reviewed.report is batch.plan-resources-with-bookings(jobs, venues, outside, 100)
  batch.explain-resource-plan(jobs.reverse(), venues.reverse(), outside, 100) is reviewed
end

check "room closures are different from portable reservations":
  closed = [list: rooms.venue("Alder", 12, [list: "screen"], [list: repair.span(0, 1)])]
  reviewed = batch.explain-resource-plan([list: a], closed, outside, 100)
  reviewed.omissions is [list: batch.omission("A", batch.no-room-time)]
end

check "some blocked choices do not make a selected omission an external booking":
  another = job("F", "lab", 1, 3, [list: "camera"])
  reviewed = batch.explain-resource-plan([list: e, another], venues, outside, 100)
  reviewed.omissions is [list: batch.omission("F", batch.not-selected)]
end

check "no explanation is emitted without certification, or when everyone fits":
  exhausted = batch.explain-resource-plan(jobs, venues, outside, 1)
  batch.report-plan(exhausted.report) is batch.search-limit
  exhausted.omissions is empty
  rejected = batch.explain-resource-plan(jobs, venues,
    [list: batch.resource-booking("", repair.span(1, 2))], 100)
  batch.report-plan(rejected.report) is
    batch.invalid-batch("existing equipment booking ID must not be empty")
  rejected.omissions is empty
  batch.explain-resource-plan([list: e], venues, outside, 100).omissions is empty
  batch.explain-resource-plan(empty, empty, empty, 100).omissions is empty
end
