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

case-study = outage(timetable, catalogue, existing, "Alder", incident-window)
wanted = batch.resource-request(batch.request("workshop",
  rooms.meeting(r(605, 690), 20, 605, 8, [list: "screen"])), [list: "camera"])
expected-kept = [list: before, after, kit-user, in-other]
expected-rooms = [list:
  rooms.venue("Alder", 14, [list: "screen"], [list: r(675, 690), incident-window, r(580, 605), r(655, 675)]),
  rooms.venue("Birch", 14, [list: "screen"], [list: r(605, 615)]),
  rooms.venue("Cedar", 10, empty, [list: r(625, 640)])]
expected-kit = existing + [list: batch.resource-booking("camera", r(625, 640))]

check "one outage displaces only intersecting assignments in the closed room":
  case-study is incident.ready([list: wanted], expected-kept, expected-rooms, expected-kit)
  outage(timetable.reverse(), catalogue.reverse(), existing, "Alder", incident-window) is case-study
  ids(expected-kept) is [list: "briefing", "cleanup", "filming", "talk"]
  answer(case-study) is batch.solved([list: batch.scheduled("workshop", "Birch", 640, 660)], empty, 35)
  review = verify.check-feasible(answer(case-study), [list: wanted], expected-rooms, expected-kit)
  review is verify.feasible(1, 35)
end

check "half-open boundaries and retention are preserved even with no displacement":
  diagnosis(outage(timetable, catalogue, existing, "Alder", r(675, 700))) is "ready"
  answer(outage(timetable, catalogue, existing, "Alder", r(675, 700))) is batch.solved(empty, empty, 0)
  answer(outage(timetable, catalogue, existing, "Cedar", r(640, 650))) is batch.solved(empty, empty, 0)
  answer(outage(empty, catalogue, existing, "Cedar", r(600, 650))) is batch.solved(empty, empty, 0)
end

check "an invalid pre-incident timetable cannot become a plausible repair":
  outage(timetable, catalogue, existing, "Unknown", incident-window) is incident.rejected("unknown closed room: Unknown")
  outage(timetable, catalogue, existing, "Alder", r(3, 3)) is incident.rejected("invalid closure interval")
  outage(timetable, catalogue, existing, "Alder", r(5/2, 6)) is incident.rejected("invalid closure interval")
  diagnosis(outage([list: affected, affected], catalogue, empty, "Alder", incident-window))
    is "invalid timetable: invalid schedule: duplicate request ID: workshop"
  ghost = meeting("ghost", "Dune", 605, 620, r(605, 620), empty, empty)
  diagnosis(outage([list: ghost], catalogue, empty, "Alder", incident-window))
    is "invalid timetable: unknown room for ghost: Dune"
  conflict = meeting("another", "Alder", 610, 625, r(610, 625), empty, empty)
  diagnosis(outage([list: affected, conflict], catalogue, empty, "Alder", incident-window))
    is "invalid timetable: room overlap for workshop with another"
  clash = meeting("camera-clash", "Cedar", 610, 625, r(610, 625), empty, [list: "camera"])
  diagnosis(outage([list: clash, affected], catalogue, empty, "Alder", incident-window))
    is "invalid timetable: equipment overlap for workshop with camera-clash"
  outside = meeting("bad-window", "Alder", 605, 625, r(610, 640), empty, empty)
  diagnosis(outage([list: outside], catalogue, empty, "Alder", incident-window))
    is "invalid timetable: outside window for bad-window"
end

check "reopening permits reuse; an outage starting inside a booking still displaces it":
  answer(outage([list: affected], [list: alder], empty, "Alder", r(610, 615))) is
    batch.solved([list: batch.scheduled("workshop", "Alder", 615, 635)], empty, 10)
  diagnosis(outage([list: affected], catalogue,
      [list: batch.resource-booking("camera", r(620, 621))], "Alder", incident-window)) is
    "invalid timetable: fixed equipment booking conflicts with workshop"
  diagnosis(outage([list: affected], catalogue,
      [list: batch.resource-booking("camera", r(625, 625))], "Alder", incident-window)) is
    "invalid timetable: invalid schedule: invalid existing equipment booking: camera"
  diagnosis(outage(timetable, [list: alder, birch, birch, cedar], existing, "Alder", incident-window))
    is "invalid timetable: invalid schedule: duplicate room ID: Birch"
end
