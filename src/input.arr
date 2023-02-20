provide: parse-plan, load-plan, plan, is-plan, parse-batch, load-batch, parse-pruned-batch, load-pruned-batch,
  batch-plan, is-batch-plan, parse-equipment-batch, load-equipment-batch,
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
