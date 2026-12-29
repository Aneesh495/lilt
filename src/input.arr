provide: parse-plan, load-plan, plan, is-plan, parse-batch, load-batch, parse-pruned-batch, load-pruned-batch,
  batch-plan, is-batch-plan, parse-equipment-batch, load-equipment-batch,
  parse-capacity-batch, load-capacity-batch, parse-policy-batch, load-policy-batch, parse-robust-batch, load-robust-batch, parse-recourse-batch, load-recourse-batch, parse-joint-batch, load-joint-batch, pool-demand,
  bind, object, whole, word, words, decode-array, field, read-json, read-schedule,
  interval, catalogue, equipment-claims, equipment-bookings end
provide-types *

import either as E
import lilt-native as native
import json-structs as J
import string-dict as SD
import file("repair.arr") as repair
import file("rooms.arr") as rooms
import file("batch.arr") as batch
import file("capacity.arr") as capacity
import file("priority.arr") as policy
import file("robust.arr") as robust

# The wire format stays at this boundary. The solver only sees domain values.
data Plan:
  | plan(meeting :: rooms.Meeting, catalogue :: List<rooms.Room>)
end

# The decoded limit is used only by the planner selected for this wire version.
data BatchPlan:
  | batch-plan(requests :: List<batch.Request>, catalogue :: List<rooms.Room>, search-limit :: Number)
end

data EquipmentBatchPlan:
  | equipment-batch-plan(requests :: List<batch.ResourceRequest>,
      catalogue :: List<rooms.Room>, bookings :: List<batch.ResourceBooking>, state-limit :: Number)
end

data CapacityBatchPlan:
  | capacity-batch-plan(requests :: List<capacity.PoolRequest>,
      catalogue :: List<rooms.Room>, equipment-bookings :: List<batch.ResourceBooking>,
      pools :: List<capacity.Pool>, pool-bookings :: List<capacity.Held>, state-limit :: Number)
end

data PolicyBatchPlan:
  | policy-batch-plan(requests :: List<policy.PolicyRequest>,
      catalogue :: List<rooms.Room>, equipment-bookings :: List<batch.ResourceBooking>,
      pools :: List<capacity.Pool>, pool-bookings :: List<capacity.Held>, state-limit :: Number)
end

type JsonFields = SD.StringDict<J.JSON>
type Result<a> = E.Either<String, a>

fun bind<a, b>(value :: Result<a>, next :: (a -> Result<b>)) -> Result<b>:
  cases (E.Either) value:
    | left(problem) => E.left(problem)
    | right(parsed) => next(parsed)
  end
end

fun object(value :: J.JSON, path :: String) -> Result<JsonFields>:
  cases (J.JSON) value:
    | j-obj(fields) => E.right(fields)
    | else => E.left(path + " must be an object")
  end
end

fun whole(value :: J.JSON, path :: String) -> Result<Number>:
  cases (J.JSON) value:
    | j-num(n) =>
      if num-is-integer(n) and (num-abs(n) <= 2147483647): E.right(n)
      else: E.left(path + " must be a bounded whole number")
      end
    | else => E.left(path + " must be a bounded whole number")
  end
end

fun word(value :: J.JSON, path :: String) -> Result<String>:
  cases (J.JSON) value:
    | j-str(s) =>
      if string-length(s) > 0: E.right(s)
      else: E.left(path + " must not be empty")
      end
    | else => E.left(path + " must be a string")
  end
end

fun sequence<a>(values :: List<J.JSON>, path :: String, index :: Number,
    decode :: (J.JSON, String -> Result<a>), reversed :: List<a>) -> Result<List<a>>:
  cases (List) values:
    | empty => E.right(reversed.reverse())
    | link(value, rest) =>
      item-path = path + "[" + num-to-string(index) + "]"
      bind(decode(value, item-path),
        lam(parsed): sequence(rest, path, index + 1, decode, link(parsed, reversed)) end)
  end
end

fun decode-array<a>(value :: J.JSON, path :: String, decode :: (J.JSON, String -> Result<a>))
    -> Result<List<a>>:
  cases (J.JSON) value:
    | j-arr(values) => sequence(values, path, 0, decode, empty)
    | else => E.left(path + " must be an array")
  end
end

fun field<a>(obj :: JsonFields, key :: String, path :: String,
    decode :: (J.JSON, String -> Result<a>)) -> Result<a>:
  child = path + "." + key
  cases (Option) obj.get(key):
    | none => E.left(child + " is required")
    | some(value) => decode(value, child)
  end
end

fun words(value :: J.JSON, path :: String) -> Result<List<String>>:
  decode-array(value, path, word)
end

fun interval(value :: J.JSON, path :: String) -> Result<repair.Interval>:
  bind(object(value, path), lam(obj):
      bind(field(obj, "start", path, whole), lam(start):
          bind(field(obj, "stop", path, whole), lam(stop):
              E.right(repair.span(start, stop))
            end)
        end)
    end)
end

fun intervals(value :: J.JSON, path :: String) -> Result<List<repair.Interval>>:
  decode-array(value, path, interval)
end

fun meeting(value :: J.JSON, path :: String) -> Result<rooms.Meeting>:
  bind(object(value, path), lam(obj):
      bind(field(obj, "window", path, interval), lam(window):
          bind(field(obj, "duration", path, whole), lam(duration):
              bind(field(obj, "preferred", path, whole), lam(preferred):
                  bind(field(obj, "attendees", path, whole), lam(attendees):
                      bind(field(obj, "equipment", path, words), lam(equipment):
                          E.right(rooms.meeting(window, duration, preferred, attendees, equipment))
                        end)
                    end)
                end)
            end)
        end)
    end)
end

fun room(value :: J.JSON, path :: String) -> Result<rooms.Room>:
  bind(object(value, path), lam(obj):
      bind(field(obj, "id", path, word), lam(id):
          bind(field(obj, "seats", path, whole), lam(seats):
              bind(field(obj, "equipment", path, words), lam(equipment):
                  bind(field(obj, "blocked", path, intervals), lam(blocked):
                      E.right(rooms.venue(id, seats, equipment, blocked))
                    end)
                end)
            end)
        end)
    end)
end

fun catalogue(value :: J.JSON, path :: String) -> Result<List<rooms.Room>>:
  decode-array(value, path, room)
end

fun decode-plan(value :: J.JSON) -> Result<Plan>:
  bind(object(value, "$"), lam(obj):
      bind(field(obj, "version", "$", whole), lam(version):
          if version == 1:
            bind(field(obj, "meeting", "$", meeting), lam(need):
                bind(field(obj, "rooms", "$", catalogue), lam(venues):
                    E.right(plan(need, venues))
                  end)
              end)
          else: E.left("unsupported schedule version: " + num-to-string(version))
          end
        end)
    end)
end



fun request(value :: J.JSON, path :: String) -> Result<batch.Request>:
  bind(object(value, path), lam(obj):
      bind(field(obj, "id", path, word), lam(id):
          bind(field(obj, "meeting", path, meeting), lam(need):
              E.right(batch.request(id, need))
            end)
        end)
    end)
end

fun requests(value :: J.JSON, path :: String) -> Result<List<batch.Request>>:
  decode-array(value, path, request)
end

fun batch-fields<a, b>(obj :: JsonFields, limit-field :: String,
    read-requests :: (J.JSON, String -> Result<List<a>>),
    assemble :: (List<a>, List<rooms.Room>, Number -> Result<b>)) -> Result<b>:
  bind(field(obj, "requests", "$", read-requests), lam(jobs):
      bind(field(obj, "rooms", "$", catalogue), lam(venues):
          bind(field(obj, limit-field, "$", whole), lam(limit):
              assemble(jobs, venues, limit)
            end)
        end)
    end)
end

fun decode-batch(value :: J.JSON, expected :: Number, limit-field :: String,
    version-label :: String) -> Result<BatchPlan>:
  bind(object(value, "$"), lam(obj):
      bind(field(obj, "version", "$", whole), lam(version):
          if version == expected:
            batch-fields(obj, limit-field, requests, lam(jobs, venues, limit):
                E.right(batch-plan(jobs, venues, limit))
              end)
          else: E.left("unsupported " + version-label + " schedule version: " + num-to-string(version))
          end
        end)
    end)
end

fun unique-claims(remaining :: List<String>, seen :: List<String>, path :: String,
    index :: Number) -> Result<List<String>>:
  cases (List) remaining:
    | empty => E.right(seen.reverse())
    | link(claim, more) =>
      if seen.member(claim):
        E.left(path + "[" + num-to-string(index) + "] duplicates an earlier resource ID")
      else: unique-claims(more, link(claim, seen), path, index + 1)
      end
  end
end

fun equipment-claims(value :: J.JSON, path :: String) -> Result<List<String>>:
  cases (J.JSON) value:
    | j-arr(items) =>
      if items.length() > 8: E.left(path + " allows at most 8 claims")
      else: bind(words(value, path), lam(ids): unique-claims(ids, empty, path, 0) end)
      end
    | else => E.left(path + " must be an array")
  end
end

fun equipment-request(value :: J.JSON, path :: String) -> Result<batch.ResourceRequest>:
  bind(object(value, path), lam(obj):
      bind(request(value, path), lam(base):
          bind(field(obj, "resources", path, equipment-claims), lam(ids):
              E.right(batch.resource-request(base, ids))
            end)
        end)
    end)
end

fun equipment-requests(value :: J.JSON, path :: String) -> Result<List<batch.ResourceRequest>>:
  decode-array(value, path, equipment-request)
end

fun read-json(text :: String) -> Result<J.JSON>:
  cases (E.Either) native.attempt(lam(): native.parse-json(text) end):
    | left(value) => E.right(value)
    | right(error) => E.left("invalid JSON")
  end
end

fun read-schedule(path :: String) -> Result<String>:
  cases (E.Either) native.attempt(lam(): native.read-text(path) end):
    | left(text) => E.right(text)
    | right(error) => E.left("unable to read schedule: " + path)
  end
end

fun parse-plan(text :: String) -> Result<Plan>:
  bind(read-json(text), decode-plan)
end

fun load-plan(path :: String) -> Result<Plan>:
  bind(read-schedule(path), parse-plan)
end

fun parse-batch(text :: String) -> Result<BatchPlan>:
  bind(read-json(text), lam(value): decode-batch(value, 2, "search_limit", "batch") end)
end

fun load-batch(path :: String) -> Result<BatchPlan>:
  bind(read-schedule(path), parse-batch)
end


fun parse-pruned-batch(text :: String) -> Result<BatchPlan>:
  bind(read-json(text), lam(value): decode-batch(value, 3, "state_limit", "pruned batch") end)
end

fun load-pruned-batch(path :: String) -> Result<BatchPlan>:
  bind(read-schedule(path), parse-pruned-batch)
end


fun equipment-booking(value :: J.JSON, path :: String) -> Result<batch.ResourceBooking>:
  bind(object(value, path), lam(obj):
      bind(field(obj, "resource_id", path, word), lam(id):
          bind(field(obj, "blocked", path, interval), lam(blocked):
              if repair.valid-span(blocked): E.right(batch.resource-booking(id, blocked))
              else: E.left(path + ".blocked must have start < stop")
              end
            end)
        end)
    end)
end

fun equipment-bookings(value :: J.JSON, path :: String) -> Result<List<batch.ResourceBooking>>:
  cases (J.JSON) value:
    | j-arr(items) =>
      if items.length() > 64: E.left(path + " allows at most 64 bookings")
      else: sequence(items, path, 0, equipment-booking, empty)
      end
    | else => E.left(path + " must be an array")
  end
end

fun decode-equipment-batch(value :: J.JSON) -> Result<EquipmentBatchPlan>:
  bind(object(value, "$"), lam(obj):
      bind(field(obj, "version", "$", whole), lam(version):
          if (version == 4) or (version == 5):
            batch-fields(obj, "state_limit", equipment-requests, lam(jobs, venues, limit):
                if version == 4: E.right(equipment-batch-plan(jobs, venues, empty, limit))
                else:
                  bind(field(obj, "equipment_bookings", "$", equipment-bookings), lam(bookings):
                      E.right(equipment-batch-plan(jobs, venues, bookings, limit))
                    end)
                end
              end)
          else: E.left("unsupported equipment batch schedule version: " + num-to-string(version))
          end
        end)
    end)
end

fun parse-equipment-batch(text :: String) -> Result<EquipmentBatchPlan>:
  bind(read-json(text), decode-equipment-batch)
end

fun load-equipment-batch(path :: String) -> Result<EquipmentBatchPlan>:
  bind(read-schedule(path), parse-equipment-batch)
end

# Version 6 is a separate explicit wire contract for cumulative capacity.
fun pool-demand(value :: J.JSON, path :: String) -> Result<capacity.Demand>:
  bind(object(value, path), lam(obj):
    bind(field(obj, "pool_id", path, word), lam(id):
      bind(field(obj, "units", path, whole), lam(units):
        E.right(capacity.demand(id, units))
      end)
    end)
  end)
end

fun pool-demands(value :: J.JSON, path :: String) -> Result<List<capacity.Demand>>:
  decode-array(value, path, pool-demand)
end

fun capacity-request(value :: J.JSON, path :: String) -> Result<capacity.PoolRequest>:
  bind(object(value, path), lam(obj):
    bind(equipment-request(value, path), lam(base):
      bind(field(obj, "pool_demands", path, pool-demands), lam(demands):
        E.right(capacity.pool-request(base, demands))
      end)
    end)
  end)
end

fun capacity-requests(value :: J.JSON, path :: String) -> Result<List<capacity.PoolRequest>>:
  decode-array(value, path, capacity-request)
end

fun pool-definition(value :: J.JSON, path :: String) -> Result<capacity.Pool>:
  bind(object(value, path), lam(obj):
    bind(field(obj, "id", path, word), lam(id):
      bind(field(obj, "units", path, whole), lam(units):
        E.right(capacity.pool(id, units))
      end)
    end)
  end)
end

fun pool-definitions(value :: J.JSON, path :: String) -> Result<List<capacity.Pool>>:
  decode-array(value, path, pool-definition)
end

fun held-pool(value :: J.JSON, path :: String) -> Result<capacity.Held>:
  bind(object(value, path), lam(obj):
    bind(field(obj, "id", path, word), lam(id):
      bind(field(obj, "pool_id", path, word), lam(pool-id):
        bind(field(obj, "blocked", path, interval), lam(blocked):
          bind(field(obj, "units", path, whole), lam(units):
            E.right(capacity.held(id, pool-id, blocked, units))
          end)
        end)
      end)
    end)
  end)
end

fun held-pools(value :: J.JSON, path :: String) -> Result<List<capacity.Held>>:
  decode-array(value, path, held-pool)
end

fun decode-capacity-batch(value :: J.JSON) -> Result<CapacityBatchPlan>:
  bind(object(value, "$"), lam(obj):
    bind(field(obj, "version", "$", whole), lam(version):
      if version <> 6:
        E.left("unsupported capacity schedule version: " + num-to-string(version))
      else:
        batch-fields(obj, "state_limit", capacity-requests, lam(jobs, venues, limit):
          bind(field(obj, "equipment_bookings", "$", equipment-bookings), lam(exclusive):
            bind(field(obj, "pools", "$", pool-definitions), lam(pools):
              bind(field(obj, "pool_bookings", "$", held-pools), lam(bookings):
                E.right(capacity-batch-plan(jobs, venues, exclusive, pools, bookings, limit))
              end)
            end)
          end)
        end)
      end
    end)
  end)
end

fun parse-capacity-batch(text :: String) -> Result<CapacityBatchPlan>:
  bind(read-json(text), decode-capacity-batch)
end

fun load-capacity-batch(path :: String) -> Result<CapacityBatchPlan>:
  bind(read-schedule(path), parse-capacity-batch)
end

# The policy batch v7 wire is separate from the incident command's wire.
fun prior-placement(value :: J.JSON, path :: String) -> Result<Option<batch.Placement>>:
  cases (J.JSON) value:
    | j-null => E.right(none)
    | else =>
      bind(object(value, path), lam(obj):
        bind(field(obj, "request_id", path, word), lam(id):
          bind(field(obj, "room_id", path, word), lam(room-id):
            bind(field(obj, "start", path, whole), lam(start):
              bind(field(obj, "stop", path, whole), lam(stop):
                if repair.valid-span(repair.span(start, stop)):
                  E.right(some(batch.scheduled(id, room-id, start, stop)))
                else: E.left(path + " must have start < stop")
                end
              end)
            end)
          end)
        end)
      end)
  end
end

fun policy-request(value :: J.JSON, path :: String) -> Result<policy.PolicyRequest>:
  bind(object(value, path), lam(obj):
    bind(capacity-request(value, path), lam(base):
      bind(field(obj, "priority", path, whole), lam(tier):
        bind(field(obj, "previous", path, prior-placement), lam(prior):
          if (tier < 0) or (tier > 3): E.left(path + ".priority must be 0..3")
          else: E.right(policy.policy-request(base, tier, prior))
          end
        end)
      end)
    end)
  end)
end

fun policy-requests(value :: J.JSON, path :: String) -> Result<List<policy.PolicyRequest>>:
  decode-array(value, path, policy-request)
end

fun decode-policy-batch(value :: J.JSON) -> Result<PolicyBatchPlan>:
  bind(object(value, "$"), lam(obj):
    bind(field(obj, "version", "$", whole), lam(version):
      if version <> 7: E.left("unsupported policy schedule version: " + num-to-string(version))
      else:
        batch-fields(obj, "state_limit", policy-requests, lam(jobs, venues, limit):
          bind(field(obj, "equipment_bookings", "$", equipment-bookings), lam(exclusive):
            bind(field(obj, "pools", "$", pool-definitions), lam(pools):
              bind(field(obj, "pool_bookings", "$", held-pools), lam(bookings):
                E.right(policy-batch-plan(jobs, venues, exclusive, pools, bookings, limit))
              end)
            end)
          end)
        end)
      end
    end)
  end)
end

fun parse-policy-batch(text :: String) -> Result<PolicyBatchPlan>:
  bind(read-json(text), decode-policy-batch)
end

fun load-policy-batch(path :: String) -> Result<PolicyBatchPlan>:
  bind(read-schedule(path), parse-policy-batch)
end


# Version 8 is a separate wire; v1–7 loaders and output contracts are unchanged.
data RobustBatchPlan:
  | robust-batch-plan(base :: PolicyBatchPlan, scenarios :: List<robust.Scenario>,
      source-sha256 :: String)
end

fun closure-item(value :: J.JSON, path :: String) -> Result<robust.RoomClosure>:
  bind(object(value, path), lam(obj):
    if obj.count() <> 2: E.left(path + " must contain room_id and blocked")
    else:
      bind(field(obj, "room_id", path, word), lam(id):
        bind(field(obj, "blocked", path, interval), lam(blocked):
          if repair.valid-span(blocked): E.right(robust.room-closure(id, blocked))
          else: E.left(path + ".blocked must have start < stop")
          end
        end)
      end)
    end
  end)
end

fun scenario-closures(value :: J.JSON, path :: String) -> Result<List<robust.RoomClosure>>:
  cases (J.JSON) value:
    | j-arr(items) =>
      if items.length() > 64: E.left(path + " allows at most 64 closures")
      else: sequence(items, path, 0, closure-item, empty)
      end
    | else => E.left(path + " must be an array")
  end
end

fun scenario-pools(value :: J.JSON, path :: String) -> Result<List<capacity.Held>>:
  cases (J.JSON) value:
    | j-arr(items) =>
      if items.length() > 64: E.left(path + " allows at most 64 holds")
      else: sequence(items, path, 0, held-pool, empty)
      end
    | else => E.left(path + " must be an array")
  end
end

fun read-scenario(value :: J.JSON, path :: String) -> Result<robust.Scenario>:
  bind(object(value, path), lam(obj):
    if obj.count() <> 4: E.left(path + " must contain id, room_closures, equipment_holds, pool_holds")
    else:
      bind(field(obj, "id", path, word), lam(id):
        bind(field(obj, "room_closures", path, scenario-closures), lam(closures):
          bind(field(obj, "equipment_holds", path, equipment-bookings), lam(exclusive):
            bind(field(obj, "pool_holds", path, scenario-pools), lam(held):
              E.right(robust.scenario(id, closures, exclusive, held))
            end)
          end)
        end)
      end)
    end
  end)
end

fun read-scenarios(value :: J.JSON, path :: String) -> Result<List<robust.Scenario>>:
  cases (J.JSON) value:
    | j-arr(items) =>
      if is-empty(items) or (items.length() > 8): E.left(path + " requires 1..8 scenarios")
      else: sequence(items, path, 0, read-scenario, empty)
      end
    | else => E.left(path + " must be an array")
  end
end

fun decode-robust-batch(value :: J.JSON, digest :: String, expected :: Number) -> Result<RobustBatchPlan>:
  bind(object(value, "$"), lam(obj):
    bind(field(obj, "version", "$", whole), lam(version):
      if version <> expected: E.left("unsupported robust schedule version: " + num-to-string(version))
      else if obj.count() <> 8: E.left("robust schedule has unexpected or missing root fields")
      else:
        batch-fields(obj, "state_limit", policy-requests, lam(jobs, venues, limit):
          bind(field(obj, "equipment_bookings", "$", equipment-bookings), lam(exclusive):
            bind(field(obj, "pools", "$", pool-definitions), lam(pools):
              bind(field(obj, "pool_bookings", "$", scenario-pools), lam(bookings):
                bind(field(obj, "scenarios", "$", read-scenarios), lam(scenarios):
                  E.right(robust-batch-plan(policy-batch-plan(jobs, venues, exclusive, pools, bookings, limit),
                    scenarios, digest))
                end)
              end)
            end)
          end)
        end)
      end
    end)
  end)
end

fun parse-robust-batch(text :: String) -> Result<RobustBatchPlan>:
  bind(read-json(text), lam(value): decode-robust-batch(value, native.sha256-text(text), 8) end)
end

fun load-robust-batch(path :: String) -> Result<RobustBatchPlan>:
  bind(read-schedule(path), parse-robust-batch)
end

fun parse-recourse-batch(text :: String) -> Result<RobustBatchPlan>:
  bind(read-json(text), lam(value): decode-robust-batch(value, native.sha256-text(text), 9) end)
end

fun load-recourse-batch(path :: String) -> Result<RobustBatchPlan>:
  bind(read-schedule(path), parse-recourse-batch)
end

# Version 10 uses the same validated input domain but a distinct objective.
fun parse-joint-batch(text :: String) -> Result<RobustBatchPlan>:
  bind(read-json(text), lam(value): decode-robust-batch(value, native.sha256-text(text), 10) end)
end

fun load-joint-batch(path :: String) -> Result<RobustBatchPlan>:
  bind(read-schedule(path), parse-joint-batch)
end
