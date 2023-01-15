provide: json-report, rejected, encode end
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

fun envelope(status :: String, fields :: List<String>) -> String:
  json-object([list: field("version", "1"), field("status", native.json-quote(status))] + fields)
end

fun placement(item :: batch.Placement) -> String:
  json-object([list:
    field("request_id", native.json-quote(item.request-id)),
    field("room_id", native.json-quote(item.room-id)),
    field("start_minute", num-to-string(item.start)),
    field("stop_minute", num-to-string(item.stop))])
end

fun effort-record(effort :: batch.SearchEffort) -> String:
  json-object([list: field("visited", num-to-string(effort.visited)),
    field("pruned", num-to-string(effort.pruned))])
end

fun rejected(reason :: String) -> JsonReport:
  json-report(envelope("invalid", [list: field("reason", native.json-quote(reason))]), 2)
end

fun encode(result :: batch.SearchReport) -> JsonReport:
  cases (batch.SearchReport) result:
    | certified(plan, effort) =>
      cases (batch.Plan) plan:
        | solved(placed, unplaced, shift) =>
          complete = is-empty(unplaced)
          encoded-plan = json-object([list:
            field("placements", json-array(placed.map(placement))),
            field("unplaced", json-array(unplaced.map(native.json-quote))),
            field("total_shift_minutes", num-to-string(shift))])
          json-report(envelope(if complete: "complete" else: "partial" end,
            [list: field("effort", effort-record(effort)), field("plan", encoded-plan)]),
            if complete: 0 else: 3 end)
        | else => rejected("internal search result has no certified plan")
      end
    | uncertified(effort) =>
      json-report(envelope("uncertified", [list:
        field("effort", effort-record(effort)),
        field("reason", native.json-quote("state limit exceeded; no optimal plan is certified"))]), 4)
    | rejected(reason) => rejected("invalid schedule: " + reason)
  end
end
