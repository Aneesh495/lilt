import file("../src/repair.arr") as repair
import file("../src/rooms.arr") as rooms
import file("../src/batch.arr") as batch
import file("../src/incident.arr") as incident
import file("../src/snapshot.arr") as snapshot

r = repair.span
catalogue = [list: rooms.venue("Alder", 20, [list: "screen"], empty),
  rooms.venue("Birch", 20, [list: "screen"], empty)]
brief = incident.booked("brief", "Alder", r(10, 20), r(10, 20), 6, empty, [list: "camera"])
workshop = incident.booked("workshop", "Birch", r(35, 45), r(30, 60),
  16, [list: "screen"], [list: "camera"])
talk = incident.booked("talk", "Removed Room", r(10, 20), r(10, 30),
  9, [list: "screen"], [list: "camera"])
other = incident.booked("other", "Alder", r(10, 20), r(10, 30), 9, empty, empty)
previous = snapshot.applied([list: workshop, brief], [list: talk, other], 120)
outages = [list: incident.room-closure("Birch", r(35, 50))]
holds = [list: batch.resource-booking("camera", r(25, 30))]
move-workshop = batch.scheduled("workshop", "Alder", 35, 45)
place-talk = batch.scheduled("talk", "Alder", 30, 40)
ready = snapshot.prepare-retries
apply = snapshot.apply-retries
reject = snapshot.retry-rejected

fun ids(preparation :: snapshot.RetryPreparation) -> List<String>:
  cases (snapshot.RetryPreparation) preparation:
    | retry-rejected(_) => empty
    | retry-ready(jobs, _, _, _, _, _) => jobs.map(lam(job :: batch.ResourceRequest): job.base.id end)
  end
end

fun solve(preparation :: snapshot.RetryPreparation) -> batch.Plan:
  cases (snapshot.RetryPreparation) preparation:
    | retry-rejected(reason) => batch.invalid-batch(reason)
    | retry-ready(jobs, _, venues, bookings, _, _) =>
      cases (batch.SearchReport) batch.plan-resources-with-bookings(jobs, venues, bookings, 10000):
        | certified(plan, _) => plan
        | uncertified(_) => batch.search-limit
        | rejected(reason) => batch.invalid-batch(reason)
      end
  end
end

check "only explicitly selected omissions join later displaced jobs":
  ids(ready(previous, empty, catalogue, holds, outages)) is [list: "workshop"]
  ids(ready(previous, [list: "talk"], catalogue, holds, outages)) is [list: "talk", "workshop"]
  ids(ready(previous, [list: "talk", "other"], catalogue, holds, outages)) is [list: "other", "talk", "workshop"]
  ids(ready(previous, [list: "other", "talk"], catalogue, holds, outages)) is [list: "other", "talk", "workshop"]
  ready(previous, [list: "brief"], catalogue, holds, outages) is reject("not a deferred meeting: brief")
  ready(previous, [list: "missing"], catalogue, holds, outages) is reject("not a deferred meeting: missing")
  ready(previous, [list: "talk", "talk"], catalogue, holds, outages) is reject("duplicate retry ID: talk")
  ready(snapshot.applied([list: brief], [list: brief], 0), empty, catalogue, empty, outages) is
    reject("snapshot contains duplicate booking IDs")
  ready(snapshot.refused("unverified"), empty, catalogue, holds, outages) is reject("unverified")
end

check "reruns honor actual reservations and keep the rest deferred":
  # This talk cannot fit: 10-20 is already held by brief, and the external
  # booking at 25 blocks the rest of the archived 10-30 request window.
  chosen = [list: "talk"]
  plan = solve(ready(previous, chosen, catalogue, holds, outages))
  plan is batch.solved([list: move-workshop], [list: "talk"], 0)
  apply(previous, chosen, catalogue, holds, outages, plan) is
    snapshot.applied([list: brief,
      incident.booked("workshop", "Alder", r(35, 45), r(30, 60), 16,
        [list: "screen"], [list: "camera"])], [list: other, talk], 0)
  apply(previous, chosen, catalogue, holds, outages,
    batch.solved([list: batch.scheduled("talk", "Birch", 10, 20), move-workshop], empty, 0)) is
      snapshot.refused("fixed equipment booking conflicts with talk")
  apply(previous, chosen, catalogue, holds, outages,
    batch.solved([list: move-workshop], empty, 0)) is snapshot.refused("missing request: talk")
  apply(previous, chosen, catalogue, holds, outages, batch.search-limit) is
    snapshot.refused("there is no completed plan to check")
end

check "once placed, an old omission becomes active in the newly assigned room":
  chosen = [list: "talk"]
  first = ready(previous, chosen, catalogue, empty, outages)
  plan = solve(first)
  plan is batch.solved([list: batch.scheduled("talk", "Alder", 20, 30), move-workshop], empty, 10)
  expected = snapshot.applied([list: brief,
      incident.booked("talk", "Alder", r(20, 30), r(10, 30), 9, [list: "screen"], [list: "camera"]),
      incident.booked("workshop", "Alder", r(35, 45), r(30, 60), 16, [list: "screen"], [list: "camera"])],
    [list: other], 10)
  apply(previous, chosen, catalogue, empty, outages, plan) is expected
  cases (snapshot.Projection) apply(previous, chosen, catalogue, empty, outages, plan):
    | applied(active, _, _) => active.length() is 3
    | refused(_) => 0 is 3
  end
  apply(previous, empty, catalogue, holds, outages, batch.solved([list: move-workshop], empty, 0)) is
    snapshot.applied([list: brief,
      incident.booked("workshop", "Alder", r(35, 45), r(30, 60), 16, [list: "screen"], [list: "camera"])],
    [list: other, talk], 0)
end

check "deferred-only retry checks the baseline but never displaces it":
  chosen = [list: "talk"]
  item = batch.scheduled("talk", "Alder", 20, 30)
  proposal = batch.solved([list: item], empty, 10)
  ids(ready(previous, chosen, catalogue, empty, empty)) is chosen
  solve(ready(previous, chosen, catalogue, empty, empty)) is proposal
  apply(previous, chosen, catalogue, empty, empty, proposal) is
    snapshot.applied([list: brief,
        incident.booked("talk", "Alder", r(20, 30), r(10, 30), 9,
          [list: "screen"], [list: "camera"]), workshop], [list: other], 10)
  solve(ready(previous, chosen, catalogue, holds, empty)) is batch.solved(empty, chosen, 0)
  ready(previous, empty, catalogue, empty, empty) is reject("no room closures or deferred IDs")
  incident.prepare-room-closures([list: brief], catalogue, empty, empty) is
    incident.rejected("no room closures")
end
