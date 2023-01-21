import file("../src/repair.arr") as repair
import file("../src/rooms.arr") as rooms
import file("../src/batch.arr") as batch

alpha = rooms.venue("Alpha", 12, [list: "screen"], empty)
beta = rooms.venue("Beta", 12, [list: "lab"], empty)
catalog = [list: alpha, beta]
kit = [list: "camera-kit"]

fun need(id :: String, start :: Number, stop :: Number, preferred :: Number,
    feature :: String) -> batch.Request:
  batch.request(id, rooms.meeting(repair.span(start, stop), 1, preferred, 4, [list: feature]))
end

a = need("A", 0, 1, 0, "screen")
b = need("B", 0, 1, 0, "lab")
b-flexible = need("B", 0, 2, 0, "lab")
b-after = need("B", 1, 2, 1, "lab")
a-in-alpha = batch.scheduled("A", "Alpha", 0, 1)
b-in-beta = batch.scheduled("B", "Beta", 0, 1)
b-in-beta-later = batch.scheduled("B", "Beta", 1, 2)

check "the room-only planner does not invent shared-resource constraints":
  batch.plan([list: a, b], catalog, 100) is
    batch.solved([list: a-in-alpha, b-in-beta], empty, 0)
end

check "one shared kit cannot be used simultaneously in different rooms":
  jobs = [list: batch.resource-request(a, kit), batch.resource-request(b, kit)]
  batch.plan-resources(jobs, catalog, 100) is
    batch.solved([list: a-in-alpha], [list: "B"], 0)
  batch.plan-resources-reference(jobs.reverse(), catalog.reverse(), 100) is
    batch.solved([list: a-in-alpha], [list: "B"], 0)
  batch.plan-resources(jobs, catalog, 1) is batch.search-limit
end

check "half-open claims can touch and still preserve the minimum movement objective":
  batch.plan-resources([list: batch.resource-request(a, kit),
      batch.resource-request(b-flexible, kit)], catalog, 100) is
    batch.solved([list: a-in-alpha, b-in-beta-later], empty, 1)
  batch.plan-resources([list: batch.resource-request(a, kit),
      batch.resource-request(b-after, kit)], catalog, 100) is
    batch.solved([list: a-in-alpha, b-in-beta-later], empty, 0)
end

check "disjoint or empty claims allow concurrent rooms":
  batch.plan-resources([list: batch.resource-request(a, kit),
      batch.resource-request(b, [list: "tripod"])], catalog, 100) is
    batch.solved([list: a-in-alpha, b-in-beta], empty, 0)
  batch.plan-resources([list: batch.resource-request(a, empty),
      batch.resource-request(b, kit)], catalog, 100) is
    batch.solved([list: a-in-alpha, b-in-beta], empty, 0)
  batch.plan-resources([list: batch.resource-request(a, [list: "camera-kit", "tripod"]),
      batch.resource-request(b, [list: "cable", "tripod"])], catalog, 100) is
    batch.solved([list: a-in-alpha], [list: "B"], 0)
end

check "room capacity and static equipment still apply":
  small = rooms.venue("Alpha", 3, [list: "screen"], empty)
  batch.plan-resources([list: batch.resource-request(a, kit)], [list: small, beta], 100) is
    batch.solved(empty, [list: "A"], 0)
end

check "disjoint claims do not override same-room or existing reservation conflicts":
  other-alpha = need("B", 0, 1, 0, "screen")
  batch.plan-resources([list: batch.resource-request(a, kit),
      batch.resource-request(other-alpha, [list: "tripod"])], catalog, 100) is
    batch.solved([list: a-in-alpha], [list: "B"], 0)
  busy = rooms.venue("Alpha", 12, [list: "screen"], [list: repair.span(0, 1)])
  batch.plan-resources([list: batch.resource-request(a, kit),
      batch.resource-request(b, kit)], [list: busy, beta], 100) is
    batch.solved([list: b-in-beta], [list: "A"], 0)
end

check "reject invalid claims before search":
  batch.plan-resources([list: batch.resource-request(a, [list: ""])], catalog, 100) is
    batch.invalid-batch("empty resource ID: A")
  batch.plan-resources([list: batch.resource-request(a, [list: "a", "a"])], catalog, 100) is
    batch.invalid-batch("duplicate resource ID for A: a")
  batch.plan-resources([list: batch.resource-request(a,
      [list: "a", "b", "c", "d", "e", "f", "g", "h", "i"])], catalog, 100) is
    batch.invalid-batch("at most 8 resource claims: A")
  batch.plan-resources([list: batch.resource-request(a, empty),
      batch.resource-request(a, kit)], catalog, 100) is
    batch.invalid-batch("duplicate request ID: A")
end

fun resource-case(a-stop :: Number, b-stop :: Number,
    a-pref :: Number, b-pref :: Number, b-claim :: List<String>) -> Boolean:
  other = need("C", 0, 3, 1, "lab")
  requests = [list: batch.resource-request(need("A", 0, a-stop, a-pref, "screen"), kit),
    batch.resource-request(need("B", 0, b-stop, b-pref, "lab"), b-claim),
    batch.resource-request(other, [list: "tripod"])]
  reference = batch.plan-resources-reference(requests, catalog, 100000)
  batch.is-solved(reference) and
    (batch.plan-resources(requests, catalog.reverse(), 100000) == reference) and
    (batch.plan-resources(requests.reverse(), catalog, 100000) == reference)
end

check "144 small schedules match exhaustive search under both input orders":
  [list: empty, kit, [list: "tripod"], [list: "camera-kit", "tripod"]].all(
    lam(claim :: List<String>):
      range(1, 4).all(lam(a-stop):
        range(1, 4).all(lam(b-stop):
          range(0, 2).all(lam(a-pref):
            range(0, 2).all(lam(b-pref):
              resource-case(a-stop, b-stop, a-pref, b-pref, claim)
            end)
          end)
        end)
      end)
    end) is true
end
