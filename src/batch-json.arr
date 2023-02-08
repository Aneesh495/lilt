provide: json-report, rejected, encode, reject-equipment, encode-equipment, reject-explanation, encode-explanation end
provide-types *

import lilt-native as native
import file("batch.arr") as batch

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
