provide: load-closure, parse-closure end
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

data Outage:
  | room-outage(room-id :: String, blocked :: repair.Interval)
end

data ClosurePlan:
  | closure-plan(timetable :: List<incident.Booking>, catalogue :: List<rooms.Room>,
      bookings :: List<batch.ResourceBooking>, outage :: Outage, state-limit :: Number)
end

fun decode-outage(value :: J.JSON, path :: String) -> Result<Outage>:
  input.bind(input.object(value, path), lam(obj):
      input.bind(input.field(obj, "room_id", path, input.word), lam(room-id):
          input.bind(input.field(obj, "blocked", path, input.interval), lam(blocked):
              E.right(room-outage(room-id, blocked))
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

fun closure-fields(obj :: Fields) -> Result<ClosurePlan>:
  input.bind(input.field(obj, "state_limit", "$", input.whole), lam(limit):
      if (limit < 1) or (limit > 100000):
        E.left("$.state_limit must be between 1 and 100000")
      else:
        input.bind(input.field(obj, "closure", "$", decode-outage), lam(closure):
            input.bind(input.field(obj, "timetable", "$", timetable), lam(entries):
                input.bind(input.field(obj, "rooms", "$", input.catalogue), lam(venues):
                    input.bind(input.field(obj, "equipment_bookings", "$", input.equipment-bookings), lam(bookings):
                        E.right(closure-plan(entries, venues, bookings, closure, limit))
                      end)
                  end)
              end)
          end)
      end
    end)
end

fun decode-closure(value :: J.JSON) -> Result<ClosurePlan>:
  input.bind(input.object(value, "$"), lam(obj):
      input.bind(input.field(obj, "version", "$", input.whole), lam(version):
          if version == 6: closure-fields(obj)
          else: E.left("unsupported room closure schedule version: " + num-to-string(version))
          end
        end)
    end)
end

fun parse-closure(text :: String) -> Result<ClosurePlan>:
  input.bind(input.read-json(text), decode-closure)
end

fun load-closure(path :: String) -> Result<ClosurePlan>:
  input.bind(input.read-schedule(path), parse-closure)
end
