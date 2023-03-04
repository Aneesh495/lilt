provide: load-closure, parse-closure, load-closures, parse-closures end
provide-types *

import either as E
import json-structs as J
import string-dict as SD
import file("input.arr") as input
import file("batch.arr") as batch
import file("repair.arr") as repair
import file("rooms.arr") as rooms
import file("incident.arr") as incident

type Result<a> = E.Either<String, a>
type Fields = SD.StringDict<J.JSON>

data ClosurePlan:
  | closure-plan(timetable :: List<incident.Booking>, catalogue :: List<rooms.Room>,
      bookings :: List<batch.ResourceBooking>, outages :: List<incident.RoomClosure>, state-limit :: Number)
end

fun decode-outage(value :: J.JSON, path :: String) -> Result<incident.RoomClosure>:
  input.bind(input.object(value, path), lam(obj):
      input.bind(input.field(obj, "room_id", path, input.word), lam(room-id):
          input.bind(input.field(obj, "blocked", path, input.interval), lam(blocked):
              E.right(incident.room-closure(room-id, blocked))
            end)
        end)
    end)
end

fun booking-details(obj :: Fields, path :: String, id :: String, room-id :: String,
    slot :: repair.Interval) -> Result<incident.Booking>:
  input.bind(input.field(obj, "window", path, input.interval), lam(window):
      input.bind(input.field(obj, "attendees", path, input.whole), lam(attendees):
          input.bind(input.field(obj, "equipment", path, input.words), lam(equipment):
              input.bind(input.field(obj, "resources", path, input.equipment-claims), lam(resources):
                  E.right(incident.booked(id, room-id, slot, window, attendees, equipment, resources))
                end)
            end)
        end)
    end)
end

fun decode-booking(value :: J.JSON, path :: String) -> Result<incident.Booking>:
  input.bind(input.object(value, path), lam(obj):
      input.bind(input.field(obj, "id", path, input.word), lam(id):
          input.bind(input.field(obj, "room_id", path, input.word), lam(room-id):
              input.bind(input.field(obj, "slot", path, input.interval), lam(slot):
                  booking-details(obj, path, id, room-id, slot)
                end)
            end)
        end)
    end)
end

fun timetable(value :: J.JSON, path :: String) -> Result<List<incident.Booking>>:
  input.decode-array(value, path, decode-booking)
end

fun decode-indexed-outage(value :: J.JSON, path :: String) -> Result<incident.RoomClosure>:
  input.bind(decode-outage(value, path), lam(outage):
      if repair.valid-span(outage.interval): E.right(outage)
      else: E.left(path + ".blocked has an invalid closure interval")
      end
    end)
end

fun closure-list(value :: J.JSON, path :: String) -> Result<List<incident.RoomClosure>>:
  input.bind(input.decode-array(value, path, decode-indexed-outage), lam(entries):
      if is-empty(entries): E.left(path + " must contain at least one room closure")
      else: E.right(entries)
      end
    end)
end

# Both wire versions hand the planner the same typed closure list. Version 6
# still expects its original singular field and keeps its error messages.
fun requested-closures(obj :: Fields, multiple :: Boolean) -> Result<List<incident.RoomClosure>>:
  if multiple:
    cases (Option) obj.get("closure"):
      | some(_) => E.left("version 7 must not include the singular closure field")
      | none => input.field(obj, "closures", "$", closure-list)
    end
  else:
    input.bind(input.field(obj, "closure", "$", decode-outage), lam(entry):
        E.right([list: entry])
      end)
  end
end

fun closure-fields(obj :: Fields, multiple :: Boolean) -> Result<ClosurePlan>:
  input.bind(input.field(obj, "state_limit", "$", input.whole), lam(limit):
      if (limit < 1) or (limit > 100000):
        E.left("$.state_limit must be between 1 and 100000")
      else:
        input.bind(requested-closures(obj, multiple), lam(closures):
            input.bind(input.field(obj, "timetable", "$", timetable), lam(entries):
                input.bind(input.field(obj, "rooms", "$", input.catalogue), lam(venues):
                    input.bind(input.field(obj, "equipment_bookings", "$", input.equipment-bookings), lam(bookings):
                        E.right(closure-plan(entries, venues, bookings, closures, limit))
                      end)
                  end)
              end)
          end)
      end
    end)
end

fun decode-closure(value :: J.JSON, multiple :: Boolean) -> Result<ClosurePlan>:
  input.bind(input.object(value, "$"), lam(obj):
      input.bind(input.field(obj, "version", "$", input.whole), lam(version):
          expected = if multiple: 7 else: 6 end
          if version == expected: closure-fields(obj, multiple)
          else:
            name = if multiple: "multi-room closure" else: "room closure" end
            E.left("unsupported " + name + " schedule version: " + num-to-string(version))
          end
        end)
    end)
end

fun parse-closure(text :: String) -> Result<ClosurePlan>:
  input.bind(input.read-json(text), lam(value): decode-closure(value, false) end)
end

fun parse-closures(text :: String) -> Result<ClosurePlan>:
  input.bind(input.read-json(text), lam(value): decode-closure(value, true) end)
end

fun load-closure(path :: String) -> Result<ClosurePlan>:
  input.bind(input.read-schedule(path), parse-closure)
end

fun load-closures(path :: String) -> Result<ClosurePlan>:
  input.bind(input.read-schedule(path), parse-closures)
end
