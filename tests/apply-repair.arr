import file("../src/repair.arr") as repair
import file("../src/rooms.arr") as rooms
import file("../src/batch.arr") as batch
import file("../src/incident.arr") as incident
import file("../src/snapshot.arr") as snapshot

r = repair.span
alder = rooms.venue("Alder", 20, [list: "screen"], [list: r(675, 690)])
birch = rooms.venue("Birch", 20, [list: "screen"], empty)
cedar = rooms.venue("Cedar", 12, empty, empty)
catalogue = [list: birch, cedar, alder]
brief = incident.booked("brief", "Alder", r(580, 605), r(580, 605), 10, empty, empty)
workshop = incident.booked("workshop", "Alder", r(605, 625), r(605, 690),
  16, [list: "screen"], [list: "camera"])
talk = incident.booked("talk", "Birch", r(605, 615), r(605, 615), 9, [list: "screen"], empty)
film = incident.booked("film", "Cedar", r(625, 640), r(625, 640), 6, empty, [list: "camera"])
timetable = [list: workshop, talk, brief, film]
outside = [list: batch.resource-booking("camera", r(660, 665))]
alder-closed = incident.room-closure("Alder", r(605, 655))
birch-closed = incident.room-closure("Birch", r(609, 615))
closures = [list: alder-closed, birch-closed]
move = batch.scheduled("workshop", "Birch", 640, 660)
rebooked = incident.booked("workshop", "Birch", r(640, 660), r(605, 690),
  16, [list: "screen"], [list: "camera"])
partial = batch.solved([list: move], [list: "talk"], 35)
apply = snapshot.apply-repair

check "partial repair retains full requirements and never books an omission":
  apply(timetable, catalogue, outside, closures, partial) is
    snapshot.applied([list: brief, film, rebooked], [list: talk], 35)
  apply(timetable.reverse(), catalogue.reverse(), outside, closures.reverse(), partial) is
    snapshot.applied([list: brief, film, rebooked], [list: talk], 35)
  apply(timetable, catalogue, outside, [list: alder-closed],
      batch.solved([list: move], empty, 35)) is
    snapshot.applied([list: brief, film, talk, rebooked], empty, 35)
  tabletop = [list: brief, film, talk, workshop]
  apply(timetable, catalogue, outside, [list: incident.room-closure("Cedar", r(640, 645))],
      batch.solved(empty, empty, 0)) is snapshot.applied(tabletop, empty, 0)
  apply([list: workshop, talk], catalogue, empty, closures,
      batch.solved(empty, [list: "workshop", "talk"], 0)) is
    snapshot.applied(empty, [list: talk, workshop], 0)
  apply(empty, catalogue, outside, closures, batch.solved(empty, empty, 0)) is
    snapshot.applied(empty, empty, 0)
end

check "projection gives the same booking order for either placement order":
  alpha = incident.booked("alpha", "Cedar", r(10, 15), r(0, 30), 6, empty, empty)
  beta = incident.booked("beta", "Cedar", r(15, 20), r(0, 30), 6, empty, empty)
  shutdown = [list: incident.room-closure("Cedar", r(10, 25))]
  new-alpha = incident.booked("alpha", "Birch", r(10, 15), r(0, 30), 6, empty, empty)
  new-beta = incident.booked("beta", "Birch", r(15, 20), r(0, 30), 6, empty, empty)
  moves = [list: batch.scheduled("alpha", "Birch", 10, 15), batch.scheduled("beta", "Birch", 15, 20)]
  expected = snapshot.applied([list: new-alpha, new-beta], empty, 0)
  apply([list: beta, alpha], catalogue, empty, shutdown, batch.solved(moves, empty, 0)) is expected
  apply([list: alpha, beta], catalogue, empty, shutdown,
      batch.solved(moves.reverse(), empty, 0)) is expected
end

check "reject uncertified, stale and inconsistent plans before emitting any new booking":
  reject = snapshot.refused
  apply(timetable, catalogue, outside, closures, batch.search-limit) is
    reject("there is no completed plan to check")
  apply(timetable, catalogue, outside, closures, batch.invalid-batch("bad claim")) is
    reject("there is no completed plan to check")
  apply(timetable, catalogue, outside, closures, batch.solved([list: move], [list: "talk"], 34)) is
    reject("reported shift does not match placements")
  apply(timetable, catalogue, outside, closures, batch.solved([list: move], empty, 35)) is
    reject("missing request: talk")
  apply(timetable, catalogue, outside, closures, batch.solved([list: move], [list: "workshop", "talk"], 35)) is
    reject("duplicate request: workshop")
  apply(timetable, catalogue, outside, closures,
      batch.solved([list: batch.scheduled("brief", "Alder", 580, 605), move], [list: "talk"], 35)) is
    reject("unknown request: brief")
  apply(timetable, catalogue, outside, closures,
      batch.solved([list: batch.scheduled("workshop", "Birch", 630, 650)], [list: "talk"], 25)) is
    reject("fixed equipment booking conflicts with workshop")
  apply(timetable, catalogue, outside, closures,
      batch.solved([list: batch.scheduled("workshop", "Alder", 640, 660)], [list: "talk"], 35)) is
    reject("fixed room booking conflicts with workshop")
  apply(timetable, catalogue, outside + [list: batch.resource-booking("camera", r(650, 655))],
      closures, partial) is reject("fixed equipment booking conflicts with workshop")
  apply(timetable, catalogue, outside, empty, partial) is reject("no room closures")
  apply([list: workshop, workshop], catalogue, outside, closures, partial) is
    reject("invalid timetable: invalid schedule: duplicate request ID: workshop")
end

fun reapply(previous :: snapshot.Projection) -> snapshot.Projection:
  cases (snapshot.Projection) previous:
    | refused(reason) => snapshot.refused(reason)
    | applied(active, _unplaced, _shift) =>
      apply(active, catalogue, outside, [list: incident.room-closure("Birch", r(640, 660))],
        batch.solved([list: batch.scheduled("workshop", "Alder", 640, 660)], empty, 0))
  end
end

check "using the resulting timetable later does not make old closures permanent":
  reopened = incident.booked("workshop", "Alder", r(640, 660), r(605, 690),
    16, [list: "screen"], [list: "camera"])
  reapply(apply(timetable, catalogue, outside, closures, partial)) is
    snapshot.applied([list: brief, film, reopened], empty, 0)
end
