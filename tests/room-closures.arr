import file("../src/repair.arr") as repair
import file("../src/rooms.arr") as rooms
import file("../src/batch.arr") as batch
import file("../src/verify.arr") as verify
import file("../src/incident.arr") as incident

r = repair.span
alder = rooms.venue("Alder", 14, [list: "screen"], [list: r(675, 690)])
birch = rooms.venue("Birch", 14, [list: "screen"], empty)
cedar = rooms.venue("Cedar", 10, empty, empty)
catalogue = [list: alder, birch, cedar]
fun meeting(id, room, start, stop, window, equipment, resources):
  incident.booked(id, room, r(start, stop), window, 8, equipment, resources)
end
before = meeting("briefing", "Alder", 580, 605, r(580, 605), empty, empty)
affected = meeting("workshop", "Alder", 605, 625, r(605, 690), [list: "screen"], [list: "camera"])
after = meeting("cleanup", "Alder", 655, 675, r(655, 675), empty, empty)
in-other = meeting("talk", "Birch", 605, 615, r(605, 615), [list: "screen"], empty)
kit-user = meeting("filming", "Cedar", 625, 640, r(625, 640), empty, [list: "camera"])
timetable = [list: before, affected, after, in-other, kit-user]
existing = [list: batch.resource-booking("camera", r(660, 665))]
incident-window = r(605, 655)

fun outage(entries, open-rooms, outside, room, span):
  incident.prepare-room-closure(entries, open-rooms, outside, room, span)
end
fun ids(entries :: List<incident.Booking>) -> List<String>:
  entries.map(lam(entry): entry.id end)
end
fun answer(result :: incident.Preparation) -> batch.Plan:
  cases (incident.Preparation) result:
    | ready(jobs, _retained, venues, bookings) =>
      batch.report-plan(batch.plan-resources-with-bookings(jobs, venues, bookings, 10000))
    | rejected(reason) => batch.invalid-batch(reason)
  end
end
fun diagnosis(result :: incident.Preparation) -> String:
  cases (incident.Preparation) result:
    | ready(_, _, _, _) => "ready"
    | rejected(reason) => reason
  end
end

c = incident.room-closure
fun batch-outage(entries, venues, calendar, closures):
  incident.prepare-room-closures(entries, venues, calendar, closures)
end

closures = [list: c("Alder", r(615, 630)), c("Birch", r(609, 615)),
  c("Alder", r(605, 616)), c("Alder", r(630, 640)), c("Alder", r(606, 607)),
  c("Alder", r(650, 655))]
workshop = batch.resource-request(batch.request("workshop",
  rooms.meeting(r(605, 690), 20, 605, 8, [list: "screen"])), [list: "camera"])
talk = batch.resource-request(batch.request("talk",
  rooms.meeting(r(605, 615), 10, 605, 8, [list: "screen"])), empty)
expected-rooms = [list:
  rooms.venue("Alder", 14, [list: "screen"],
    [list: r(675, 690), r(605, 640), r(650, 655), r(580, 605), r(655, 675)]),
  rooms.venue("Birch", 14, [list: "screen"], [list: r(609, 615)]),
  rooms.venue("Cedar", 10, empty, [list: r(625, 640)])]
expected-kit = existing + [list: batch.resource-booking("camera", r(625, 640))]
expected = incident.ready([list: talk, workshop], [list: before, after, kit-user],
  expected-rooms, expected-kit)

check "outage union is per room; bookings and held equipment are partitioned once":
  actual = batch-outage(timetable, catalogue, existing, closures)
  actual is expected
  batch-outage(timetable.reverse(), catalogue.reverse(), existing, closures.reverse()) is expected
  batch-outage(timetable, catalogue, existing,
    closures + [list: c("Alder", r(615, 630)), c("Birch", r(609, 615))]) is expected
  answer(actual) is batch.solved([list: batch.scheduled("workshop", "Birch", 640, 660)], [list: "talk"], 35)
  verify.check-feasible(answer(actual), [list: talk, workshop], expected-rooms, expected-kit)
    is verify.feasible(1, 35)
end

check "a single closure preserves the original API and end-at-start boundaries":
  batch-outage(timetable, catalogue, existing, [list: c("Alder", incident-window)]) is
    outage(timetable, catalogue, existing, "Alder", incident-window)
  quiet = batch-outage(timetable, catalogue, existing,
    [list: c("Cedar", r(600, 625)), c("Cedar", r(640, 645))])
  answer(quiet) is batch.solved(empty, empty, 0)
  batch-outage(empty, catalogue, existing, [list: c("Birch", r(600, 605))]) is
    outage(empty, catalogue, existing, "Birch", r(600, 605))
end

check "validate every closure and the baseline before returning any repair":
  diagnosis(batch-outage(timetable, catalogue, existing, empty)) is "no room closures"
  diagnosis(batch-outage(timetable, catalogue, existing,
    [list: c("Alder", r(7, 8)), c("Birch", r(10, 10))])) is "invalid closure interval"
  diagnosis(batch-outage(timetable, catalogue, existing,
    [list: c("Alder", r(7, 8)), c("Ghost", r(10, 11))])) is "unknown closed room: Ghost"
  diagnosis(batch-outage(timetable, catalogue, existing,
    [list: c("Zeta", r(600, 601)), c("Alpha", r(600, 601))])) is "unknown closed room: Alpha"
  diagnosis(batch-outage([list: affected, affected], catalogue, existing, closures)) is
    "invalid timetable: invalid schedule: duplicate request ID: workshop"
  diagnosis(batch-outage(timetable, catalogue, existing,
    [list: c("Ghost", r(600, 601)), c("Alder", r(1/2, 9))])) is "invalid closure interval"
end

check "equal starts retain the longer closure and a real gap remains usable":
  short = c("Alder", r(600, 605))
  long = c("Alder", r(600, 640))
  later = c("Alder", r(650, 660))
  gap-job = meeting("setup", "Alder", 610, 620, r(610, 660), empty, empty)
  forward = batch-outage([list: gap-job], [list: alder], empty, [list: short, long, later])
  backward = batch-outage([list: gap-job], [list: alder], empty, [list: later, long, short])
  forward is backward
  answer(forward) is batch.solved([list: batch.scheduled("setup", "Alder", 640, 650)], empty, 30)
end
