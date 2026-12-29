provide: json-report, rejected, encode, reject-equipment, encode-equipment, reject-explanation, encode-explanation, reject-closure, encode-closure, reject-snapshot, encode-snapshot, encode-next-incident, encode-retry-closure, reject-retry-closure, reject-capacity, encode-capacity, reject-policy, encode-policy, reject-robust, encode-robust, reject-recourse, encode-recourse, reject-joint, encode-joint end
provide-types *

import lilt-native as native
import file("batch.arr") as batch
import file("capacity.arr") as capacity
import file("priority.arr") as policy
import file("robust.arr") as robust
import file("incident.arr") as incident
import file("repair.arr") as repair
import file("snapshot.arr") as snapshot
import file("incident-input.arr") as incident-input
import file("rooms.arr") as rooms

# The CLI owns which stream to use; this module owns its versioned wire format.
data JsonReport:
  | json-report(text :: String, code :: Number)
end

fun field(name :: String, value :: String) -> String:
  native.json-quote(name) + ":" + value
end

fun json-object(fields :: List<String>) -> String:
  "{" + fields.join-str(",") + "}"
end

fun json-array(items :: List<String>) -> String:
  "[" + items.join-str(",") + "]"
end

fun envelope(version :: String, status :: String, fields :: List<String>) -> String:
  json-object([list: field("version", version), field("status", native.json-quote(status))] + fields)
end

fun placement-fields(item :: batch.Placement) -> List<String>:
  [list:
    field("request_id", native.json-quote(item.request-id)),
    field("room_id", native.json-quote(item.room-id)),
    field("start_minute", num-to-string(item.start)),
    field("stop_minute", num-to-string(item.stop))]
end

fun placement(item :: batch.Placement) -> String:
  json-object(placement-fields(item))
end

fun placement-with-claims(item :: batch.Placement, jobs :: List<batch.ResourceRequest>) -> String:
  claims = batch.claims-for(item.request-id, jobs).sort-by(
    lam(a :: String, b :: String): a < b end, lam(a :: String, b :: String): a == b end)
  json-object(placement-fields(item) +
    [list: field("resources", json-array(claims.map(native.json-quote)))])
end

fun effort-record(effort :: batch.SearchEffort) -> String:
  json-object([list: field("visited", num-to-string(effort.visited)),
    field("pruned", num-to-string(effort.pruned))])
end

fun reject-with(version :: String, reason :: String) -> JsonReport:
  json-report(envelope(version, "invalid", [list: field("reason", native.json-quote(reason))]), 2)
end


fun rejected(reason :: String) -> JsonReport:
  reject-with("1", reason)
end

fun reject-equipment(reason :: String) -> JsonReport:
  reject-with("2", reason)
end

fun reject-explanation(reason :: String) -> JsonReport:
  reject-with("3", reason)
end

fun omission-record(item :: batch.Omission) -> String:
  reason = cases (batch.OmissionReason) item.reason:
    | no-room-time => "no-room-time"
    | fixed-equipment-booking => "fixed-equipment-booking"
    | not-selected => "not-selected"
  end
  json-object([list: field("request_id", native.json-quote(item.request-id)),
    field("reason", native.json-quote(reason))])
end

fun encode-with(version :: String, result :: batch.SearchReport,
    encode-placement :: (batch.Placement -> String), certified-fields :: List<String>) -> JsonReport:
  cases (batch.SearchReport) result:
    | certified(plan, effort) =>
      cases (batch.Plan) plan:
        | solved(placed, unplaced, shift) =>
          complete = is-empty(unplaced)
          encoded-plan = json-object([list:
            field("placements", json-array(placed.map(encode-placement))),
            field("unplaced", json-array(unplaced.map(native.json-quote))),
            field("total_shift_minutes", num-to-string(shift))])
          json-report(envelope(version, if complete: "complete" else: "partial" end,
            [list: field("effort", effort-record(effort)), field("plan", encoded-plan)] + certified-fields),
            if complete: 0 else: 3 end)
        | else => reject-with(version, "internal search result has no certified plan")
      end
    | uncertified(effort) =>
      json-report(envelope(version, "uncertified", [list:
        field("effort", effort-record(effort)),
        field("reason", native.json-quote("state limit exceeded; no optimal plan is certified"))]), 4)
    | rejected(reason) => reject-with(version, "invalid schedule: " + reason)
  end
end

fun encode(result :: batch.SearchReport) -> JsonReport:
  encode-with("1", result, placement, empty)
end

fun encode-equipment(result :: batch.SearchReport, jobs :: List<batch.ResourceRequest>) -> JsonReport:
  encode-with("2", result, lam(item :: batch.Placement): placement-with-claims(item, jobs) end, empty)
end

fun encode-explanation(result :: batch.ExplainedPlan, jobs :: List<batch.ResourceRequest>) -> JsonReport:
  encode-with("3", result.report,
    lam(item :: batch.Placement): placement-with-claims(item, jobs) end,
    [list: field("omissions", json-array(result.omissions.map(omission-record)))])
end


fun reject-closure(reason :: String) -> JsonReport:
  reject-with("4", reason)
end

fun retained-record(item :: incident.Booking) -> String:
  claims = item.resources.sort-by(lam(a :: String, b :: String): a < b end,
    lam(a :: String, b :: String): a == b end)
  json-object(placement-fields(batch.scheduled(item.id, item.room-id, item.slot.start, item.slot.stop)) +
    [list: field("resources", json-array(claims.map(native.json-quote)))])
end

fun encode-closure(result :: batch.ExplainedPlan, jobs :: List<batch.ResourceRequest>,
    retained :: List<incident.Booking>) -> JsonReport:
  encode-with("4", result.report,
    lam(item :: batch.Placement): placement-with-claims(item, jobs) end,
    [list: field("displaced", json-array(jobs.map(lam(job):
            native.json-quote(job.base.id)
          end))),
      field("retained", json-array(retained.map(retained-record))),
      field("omissions", json-array(result.omissions.map(omission-record)))])
end


fun reject-retry-closure(reason :: String) -> JsonReport:
  reject-with("5", reason)
end

fun sorted-ids(ids :: List<String>) -> List<String>:
  ids.sort-by(lam(a :: String, b :: String): a < b end, lam(a :: String, b :: String): a == b end)
end

fun encode-retry-closure(result :: batch.ExplainedPlan, jobs :: List<batch.ResourceRequest>,
    retained :: List<incident.Booking>, retry-ids :: List<String>,
    deferred :: List<incident.Booking>) -> JsonReport:
  displaced = jobs.map(lam(job :: batch.ResourceRequest): job.base.id end).filter(
    lam(id :: String): not(retry-ids.member(id)) end)
  untouched = sorted-ids(deferred.map(lam(row :: incident.Booking): row.id end))
  encode-with("5", result.report,
    lam(item :: batch.Placement): placement-with-claims(item, jobs) end,
    [list: field("displaced", json-array(displaced.map(native.json-quote))),
      field("retried", json-array(sorted-ids(retry-ids).map(native.json-quote))),
      field("deferred_not_selected", json-array(untouched.map(native.json-quote))),
      field("retained", json-array(retained.map(retained-record))),
      field("omissions", json-array(result.omissions.map(omission-record)))])
end


# A snapshot is a distinct format, not a version 4 solver report or an
# incident request. It contains bookings only, not the surrounding calendars.
fun snapshot-object(status :: String, fields :: List<String>) -> String:
  json-object([list: field("kind", native.json-quote("lilt-timetable-snapshot")),
    field("version", "1"), field("status", native.json-quote(status))] + fields)
end

fun snapshot-span(item :: repair.Interval) -> String:
  json-object([list: field("start", num-to-string(item.start)),
    field("stop", num-to-string(item.stop))])
end

fun snapshot-booking(item :: incident.Booking) -> String:
  json-object([list:
    field("id", native.json-quote(item.id)),
    field("room_id", native.json-quote(item.room-id)),
    field("slot", snapshot-span(item.slot)),
    field("window", snapshot-span(item.window)),
    field("attendees", num-to-string(item.attendees)),
    field("equipment", json-array(item.equipment.map(native.json-quote))),
    field("resources", json-array(item.resources.map(native.json-quote)))])
end

fun reject-snapshot(reason :: String) -> JsonReport:
  json-report(snapshot-object("invalid", [list: field("reason", native.json-quote(reason))]), 2)
end

fun encode-snapshot(projection :: snapshot.Projection) -> JsonReport:
  cases (snapshot.Projection) projection:
    | refused(reason) => reject-snapshot(reason)
    | applied(bookings, unplaced, shift) =>
      complete = is-empty(unplaced)
      json-report(snapshot-object(if complete: "complete" else: "partial" end, [list:
        field("total_shift_minutes", num-to-string(shift)),
        field("timetable", json-array(bookings.map(snapshot-booking))),
        field("unplaced", json-array(unplaced.map(snapshot-booking)))]),
        if complete: 0 else: 3 end)
  end
end

fun room-record(room :: rooms.Room) -> String:
  json-object([list:
    field("id", native.json-quote(room.id)),
    field("seats", num-to-string(room.seats)),
    field("equipment", json-array(room.equipment.map(native.json-quote))),
    field("blocked", json-array(room.blocked.map(snapshot-span)))])
end

fun outage-record(outage :: incident.RoomClosure) -> String:
  json-object([list: field("room_id", native.json-quote(outage.room-id)),
    field("blocked", snapshot-span(outage.interval))])
end

fun outside-record(hold :: batch.ResourceBooking) -> String:
  json-object([list: field("resource_id", native.json-quote(hold.id)),
    field("blocked", snapshot-span(hold.blocked))])
end

fun encode-next-incident(plan :: incident-input.ClosurePlan) -> JsonReport:
  json-report(json-object([list:
    field("version", "7"),
    field("state_limit", num-to-string(plan.state-limit)),
    field("closures", json-array(plan.outages.map(outage-record))),
    field("rooms", json-array(plan.catalogue.map(room-record))),
    field("timetable", json-array(plan.timetable.map(snapshot-booking))),
    field("equipment_bookings", json-array(plan.bookings.map(outside-record)))]), 0)
end

fun demand-record(item :: capacity.Demand) -> String:
  json-object([list: field("pool_id", native.json-quote(item.pool-id)),
    field("units", num-to-string(item.units))])
end

fun placement-with-capacity(item :: batch.Placement, jobs :: List<capacity.PoolRequest>) -> String:
  base = jobs.map(lam(job :: capacity.PoolRequest): job.base end)
  claims = batch.claims-for(item.request-id, base).sort-by(
    lam(a :: String, b :: String): a < b end, lam(a :: String, b :: String): a == b end)
  demands = capacity.sorted-demands(capacity.demands-for(item.request-id, jobs))
  json-object(placement-fields(item) + [list:
    field("resources", json-array(claims.map(native.json-quote))),
    field("pool_demands", json-array(demands.map(demand-record)))])
end

fun reject-capacity(reason :: String) -> JsonReport:
  reject-with("6", reason)
end

fun encode-capacity(result :: batch.SearchReport, jobs :: List<capacity.PoolRequest>) -> JsonReport:
  encode-with("6", result, lam(item :: batch.Placement): placement-with-capacity(item, jobs) end, empty)
end

fun reject-policy(reason :: String) -> JsonReport:
  reject-with("7", reason)
end

fun objective-record(objective :: policy.Score) -> String:
  json-object([list:
    field("tier3", num-to-string(objective.selected.tier3)),
    field("tier2", num-to-string(objective.selected.tier2)),
    field("tier1", num-to-string(objective.selected.tier1)),
    field("tier0", num-to-string(objective.selected.tier0)),
    field("changed_prior", num-to-string(objective.changed)),
    field("total_shift", num-to-string(objective.shift))])
end

fun encode-policy(result :: policy.PolicyReport, jobs :: List<policy.PolicyRequest>) -> JsonReport:
  pooled = jobs.map(lam(job :: policy.PolicyRequest): job.base end)
  encode-slot = lam(item :: batch.Placement): placement-with-capacity(item, pooled) end
  cases (policy.PolicyReport) result:
    | policy-certified(plan, objective, effort) =>
      encode-with("7", batch.certified(plan, effort), encode-slot,
        [list: field("objective", objective-record(objective))])
    | policy-unproved(effort) =>
      encode-with("7", batch.uncertified(effort), encode-slot, empty)
    | policy-rejected(reason) => reject-policy("invalid schedule: " + reason)
  end
end


fun reject-robust(reason :: String) -> JsonReport:
  reject-with("8", reason)
end

fun encode-robust(result :: robust.RobustReport, jobs :: List<policy.PolicyRequest>,
    digest :: String) -> JsonReport:
  pooled = jobs.map(lam(job :: policy.PolicyRequest): job.base end)
  encode-slot = lam(item :: batch.Placement): placement-with-capacity(item, pooled) end
  evidence = [list: field("scenario_ids", json-array(result.scenario-ids.map(native.json-quote))),
    field("scenario_count", num-to-string(result.scenario-ids.length())),
    field("source_sha256", native.json-quote(digest))]
  cases (policy.PolicyReport) result.result:
    | policy-certified(plan, objective, effort) =>
      encode-with("8", batch.certified(plan, effort), encode-slot,
        [list: field("objective", objective-record(objective))] + evidence)
    | policy-unproved(effort) =>
      json-report(envelope("8", "uncertified", [list:
        field("effort", effort-record(effort)),
        field("reason", native.json-quote("state limit exceeded; no optimal plan is certified"))] + evidence), 4)
    | policy-rejected(reason) => reject-robust("invalid schedule: " + reason)
  end
end

# Version 9 is a conditional campaign, not a joint two-stage optimum.
fun reject-recourse(reason :: String) -> JsonReport:
  reject-with("9", reason)
end

fun recourse-plan-record(plan :: batch.Plan, objective :: policy.Score,
    effort :: batch.SearchEffort, pooled :: List<capacity.PoolRequest>) -> String:
  cases (batch.Plan) plan:
    | solved(placed, unplaced, shift) =>
      encoded = json-object([list:
        field("placements", json-array(placed.map(lam(item :: batch.Placement):
          placement-with-capacity(item, pooled) end))),
        field("unplaced", json-array(unplaced.map(native.json-quote))),
        field("total_shift_minutes", num-to-string(shift))])
      json-object([list: field("status", native.json-quote(if is-empty(unplaced): "complete" else: "partial" end)),
        field("plan", encoded), field("objective", objective-record(objective)), field("effort", effort-record(effort))])
    | else => "{}"
  end
end

fun churn-record(changes :: robust.Churn) -> String:
  json-object([list: field("moved", num-to-string(changes.moved)),
    field("removed", num-to-string(changes.removed)), field("added", num-to-string(changes.added))])
end

fun world-record(world :: robust.WorldResult, pooled :: List<capacity.PoolRequest>) -> String:
  json-object([list: field("id", native.json-quote(world.id)),
    field("result", recourse-plan-record(world.plan, world.objective, world.effort, pooled)),
    field("churn", churn-record(world.changes))])
end

fun encode-recourse(result :: robust.RecourseReport, jobs :: List<policy.PolicyRequest>,
    digest :: String) -> JsonReport:
  pooled = jobs.map(lam(job :: policy.PolicyRequest): job.base end)
  binding = [list: field("source_sha256", native.json-quote(digest))]
  cases (robust.RecourseReport) result:
    | recourse-certified(common, common-score, common-effort, worlds, worst, maximum, used) =>
      json-report(envelope("9", "certified", binding + [list:
        field("common", recourse-plan-record(common, common-score, common-effort, pooled)),
        field("worlds", json-array(worlds.map(lam(world :: robust.WorldResult): world-record(world, pooled) end))),
        field("worst", objective-record(worst)), field("max_churn", num-to-string(maximum)),
        field("total_visited", num-to-string(used))]), 0)
    | recourse-unproved(used) =>
      json-report(envelope("9", "uncertified", binding + [list:
        field("total_visited", num-to-string(used)),
        field("reason", native.json-quote("state limit exhausted; no campaign is certified"))]), 4)
    | recourse-rejected(reason) => reject-recourse("invalid schedule: " + reason)
  end
end

# Version 10 includes the entire evaluated common optimum cohort, selected
# world witnesses and exact shared-budget accounting, separately from v9.
fun reject-joint(reason :: String) -> JsonReport:
  reject-with("10", reason)
end

fun joint-plan-record(plan :: batch.Plan, pooled :: List<capacity.PoolRequest>) -> String:
  cases (batch.Plan) plan:
    | solved(placed, unplaced, shift) =>
      json-object([list:
        field("placements", json-array(placed.map(lam(item :: batch.Placement):
          placement-with-capacity(item, pooled) end))),
        field("unplaced", json-array(unplaced.map(native.json-quote))),
        field("total_shift_minutes", num-to-string(shift))])
    | else => "{}"
  end
end

fun joint-summary-record(item :: robust.JointSummary, pooled :: List<capacity.PoolRequest>) -> String:
  json-object([list: field("plan", joint-plan-record(item.common, pooled)),
    field("worst", objective-record(item.worst)),
    field("max_churn", num-to-string(item.max-churn)), field("visited", num-to-string(item.visited))])
end

fun encode-joint(result :: robust.JointReport, jobs :: List<policy.PolicyRequest>,
    digest :: String) -> JsonReport:
  pooled = jobs.map(lam(job :: policy.PolicyRequest): job.base end)
  binding = [list: field("source_sha256", native.json-quote(digest))]
  cases (robust.JointReport) result:
    | joint-certified(score, effort, selected, evaluated, used) =>
      json-report(envelope("10", "certified", binding + [list:
        field("common", recourse-plan-record(selected.common, score, effort, pooled)),
        field("evaluated", json-array(evaluated.map(lam(item :: robust.JointSummary):
          joint-summary-record(item, pooled) end))),
        field("worlds", json-array(selected.worlds.map(lam(world :: robust.WorldResult):
          world-record(world, pooled) end))),
        field("worst", objective-record(selected.worst)),
        field("max_churn", num-to-string(selected.max-churn)),
        field("total_visited", num-to-string(used))]), 0)
    | joint-unproved(used) =>
      json-report(envelope("10", "uncertified", binding + [list:
        field("total_visited", num-to-string(used)),
        field("reason", native.json-quote("state limit exhausted; no joint campaign is certified"))]), 4)
    | joint-rejected(reason) => reject-joint("invalid schedule: " + reason)
  end
end
