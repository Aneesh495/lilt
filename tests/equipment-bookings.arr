import file("../src/repair.arr") as repair
import file("../src/rooms.arr") as rooms
import file("../src/batch.arr") as batch

venues = [list: rooms.venue("Alder", 12, [list: "screen"], empty),
  rooms.venue("Birch", 12, [list: "lab"], empty)]
camera = "camera"
booked = batch.resource-booking(camera, repair.span(1, 2))
busy = [list: booked]
fun job(id :: String, feature :: String, start :: Number, stop :: Number,
    preferred :: Number, resources :: List<String>) -> batch.ResourceRequest:
  batch.resource-request(batch.request(id,
    rooms.meeting(repair.span(start, stop), 1, preferred, 4, [list: feature])), resources)
end

a = job("A", "screen", 0, 3, 1, [list: camera])
b = job("B", "lab", 0, 3, 1, [list: camera])
c = job("B", "lab", 1, 2, 1, [list: "tripod"])

fun result(jobs :: List<batch.ResourceRequest>, existing :: List<batch.ResourceBooking>,
    limit :: Number) -> batch.Plan:
  batch.report-plan(batch.plan-resources-with-bookings(jobs, venues, existing, limit))
end

check "existing bookings reject overlaps but allow both touching endpoints":
  result([list: a, b], busy, 100) is batch.solved([list:
    batch.scheduled("A", "Alder", 0, 1), batch.scheduled("B", "Birch", 2, 3)], empty, 2)
  result([list: a, c], busy, 100) is batch.solved([list:
    batch.scheduled("A", "Alder", 0, 1), batch.scheduled("B", "Birch", 1, 2)], empty, 1)
  result([list: c], busy, 100) is
    batch.solved([list: batch.scheduled("B", "Birch", 1, 2)], empty, 0)
end

check "one blocked item rules out a request that needs several items":
  both = job("B", "lab", 1, 2, 1, [list: "tripod", camera])
  result([list: both], busy, 100) is batch.solved(empty, [list: "B"], 0)
  unclaimed = job("B", "lab", 1, 2, 1, empty)
  result([list: unclaimed], busy, 100) is
    batch.solved([list: batch.scheduled("B", "Birch", 1, 2)], empty, 0)
end

check "overlapping existing entries form a union, retaining the earliest real opening":
  jobs = [list: job("A", "screen", 0, 5, 2, [list: camera])]
  reservations = [list: batch.resource-booking(camera, repair.span(0, 3)), booked,
    batch.resource-booking(camera, repair.span(2, 4))]
  result(jobs, reservations, 100) is
    batch.solved([list: batch.scheduled("A", "Alder", 4, 5)], empty, 2)
  result(jobs, reservations.reverse(), 100) is result(jobs, reservations, 100)
end

check "unchanged catalogs have the identical certification and effort":
  jobs = [list: a, b]
  expected = batch.plan-resources-report(jobs, venues, 100)
  batch.plan-resources-with-bookings(jobs, venues, empty, 100) is expected
  batch.plan-resources-with-bookings(jobs, venues,
    [list: batch.resource-booking("unused", repair.span(0, 100))], 100) is expected
end

check "bad bookings reject before search, with no partial or uncertified plan":
  result([list: a], [list: batch.resource-booking("", repair.span(1, 2))], 1) is
    batch.invalid-batch("existing equipment booking ID must not be empty")
  result([list: a], [list: batch.resource-booking(camera, repair.span(2, 2))], 1) is
    batch.invalid-batch("invalid existing equipment booking: camera")
  result([list: a], range(0, 65).map(lam(i): booked end), 1) is
    batch.invalid-batch("at most 64 existing equipment bookings")
  result([list: a], busy, 1) is batch.search-limit
end
