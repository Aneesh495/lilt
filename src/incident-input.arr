provide: load-closure, parse-closure, load-closures, parse-closures, load-next-incident, load-retry-incident end
provide-types *

import either as E
import json-structs as J
import file("snapshot.arr") as snapshot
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

data SnapshotRows:
  | snapshot-data(raw-active :: J.JSON, active :: List<incident.Booking>, deferred :: List<incident.Booking>)
end

data RetryIncident:
  | retry-incident(calendar :: ClosurePlan, previous :: snapshot.Projection, retry-ids :: List<String>)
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

fun optional-closure-list(value :: J.JSON, path :: String) -> Result<List<incident.RoomClosure>>:
  input.decode-array(value, path, decode-indexed-outage)
end

fun closure-list(value :: J.JSON, path :: String) -> Result<List<incident.RoomClosure>>:
  input.bind(optional-closure-list(value, path), lam(entries):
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

fun closure-fields(obj :: Fields,
    decode-closures :: (Fields -> Result<List<incident.RoomClosure>>)) -> Result<ClosurePlan>:
  input.bind(input.field(obj, "state_limit", "$", input.whole), lam(limit):
      if (limit < 1) or (limit > 100000):
        E.left("$.state_limit must be between 1 and 100000")
      else:
        input.bind(decode-closures(obj), lam(closures):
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

fun decode-closure-object(obj :: Fields, multiple :: Boolean) -> Result<ClosurePlan>:
  if obj.has-key("retry_ids"):
    E.left("retry_ids require a version 8 retry incident and a saved snapshot")
  else: decode-ordinary-closure(obj, multiple)
  end
end

fun decode-ordinary-closure(obj :: Fields, multiple :: Boolean) -> Result<ClosurePlan>:
  input.bind(input.field(obj, "version", "$", input.whole), lam(version):
      expected = if multiple: 7 else: 6 end
      if version == expected:
        closure-fields(obj, lam(record): requested-closures(record, multiple) end)
      else:
        name = if multiple: "multi-room closure" else: "room closure" end
        E.left("unsupported " + name + " schedule version: " + num-to-string(version))
      end
    end)
end

fun decode-closure(value :: J.JSON, multiple :: Boolean) -> Result<ClosurePlan>:
  input.bind(input.object(value, "$"), lam(obj):
      decode-closure-object(obj, multiple)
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


# Decode the archived requests to check the active/unplaced partition,
# but do not add any of them to the next incident's room or equipment calendar.
fun raw-json(value :: J.JSON, _path :: String) -> Result<J.JSON>:
  E.right(value)
end

fun partition-problem(active :: List<incident.Booking>, unplaced :: List<incident.Booking>,
    status :: String) -> Option<String>:
  if ((status == "complete") and not(is-empty(unplaced))) or
      ((status == "partial") and is-empty(unplaced)):
    some("snapshot status does not match its unplaced records")
  else:
    all-rows :: List<incident.Booking> = active + unplaced
    ids :: List<String> = all-rows.map(lam(entry :: incident.Booking): entry.id end)
    no-ids :: SD.StringDict<Boolean> = SD.make-string-dict()
    distinct = for fold(index from no-ids, id from ids):
      index.set(id, true)
    end
    if distinct.count() <> ids.length(): some("snapshot contains duplicate booking IDs")
    else: none
    end
  end
end

fun checked-snapshot-rows(obj :: Fields, status :: String) -> Result<SnapshotRows>:
  input.bind(input.field(obj, "timetable", "snapshot", raw-json), lam(raw :: J.JSON):
      input.bind(timetable(raw, "snapshot.timetable"), lam(active :: List<incident.Booking>):
          input.bind(input.field(obj, "unplaced", "snapshot", timetable), lam(unplaced :: List<incident.Booking>):
              cases (Option) partition-problem(active, unplaced, status):
                | some(reason) => E.left(reason)
                | none => E.right(snapshot-data(raw, active, unplaced))
              end
            end)
        end)
    end)
end

fun snapshot-rows(value :: J.JSON) -> Result<SnapshotRows>:
  input.bind(input.object(value, "snapshot"), lam(obj):
      input.bind(input.field(obj, "kind", "snapshot", input.word), lam(kind):
          input.bind(input.field(obj, "version", "snapshot", input.whole), lam(version):
              input.bind(input.field(obj, "status", "snapshot", input.word), lam(status):
                  if (kind <> "lilt-timetable-snapshot") or (version <> 1):
                    E.left("expected a version 1 Lilt timetable snapshot")
                  else if (status <> "complete") and (status <> "partial"):
                    E.left("snapshot status must be complete or partial")
                  else: checked-snapshot-rows(obj, status)
                  end
                end)
            end)
        end)
    end)
end

fun combine-incident(template-json :: J.JSON, snapshot-json :: J.JSON) -> Result<ClosurePlan>:
  input.bind(input.object(template-json, "$"), lam(template):
      cases (Option) template.get("timetable"):
        | some(_) => E.left("next incident must omit timetable; the snapshot supplies it")
        | none =>
          input.bind(snapshot-rows(snapshot-json), lam(rows):
              decode-closure-object(template.set("timetable", rows.raw-active), true)
            end)
      end
    end)
end

fun load-pair<a>(incident-path :: String, snapshot-path :: String,
    decode :: (J.JSON, J.JSON -> Result<a>)) -> Result<a>:
  input.bind(input.read-schedule(incident-path), lam(template):
      input.bind(input.read-json(template), lam(template-json):
          input.bind(input.read-schedule(snapshot-path), lam(saved):
              input.bind(input.read-json(saved), lam(saved-json):
                  decode(template-json, saved-json)
                end)
            end)
        end)
    end)
end

fun load-next-incident(incident-path :: String, snapshot-path :: String) -> Result<ClosurePlan>:
  load-pair(incident-path, snapshot-path, combine-incident)
end

fun nonempty-ids(value :: J.JSON, path :: String) -> Result<List<String>>:
  input.bind(input.words(value, path), lam(ids):
      if is-empty(ids): E.left(path + " must contain at least one ID")
      else: E.right(ids)
      end
    end)
end

fun decode-retry-calendar(template :: Fields, saved :: J.JSON, ids :: List<String>) -> Result<RetryIncident>:
  if template.has-key("closure"):
    E.left("version 8 must not include the singular closure field")
  else:
    input.bind(snapshot-rows(saved), lam(rows):
        # Decode the shared calendar shape using only active reservations.
        input.bind(closure-fields(template.set("timetable", rows.raw-active),
          lam(record): input.field(record, "closures", "$", optional-closure-list) end), lam(calendar):
            E.right(retry-incident(calendar, snapshot.applied(rows.active, rows.deferred, 0), ids))
          end)
      end)
  end
end

fun combine-retry-incident(spec :: J.JSON, saved :: J.JSON) -> Result<RetryIncident>:
  input.bind(input.object(spec, "$"), lam(template):
      input.bind(input.field(template, "version", "$", input.whole), lam(version):
          if version <> 8: E.left("expected a version 8 retry incident")
          else if template.has-key("timetable"):
            E.left("retry incident must omit timetable; the snapshot supplies it")
          else:
            input.bind(input.field(template, "retry_ids", "$", nonempty-ids), lam(ids):
                decode-retry-calendar(template, saved, ids)
              end)
          end
        end)
    end)
end

fun load-retry-incident(incident-path :: String, snapshot-path :: String) -> Result<RetryIncident>:
  load-pair(incident-path, snapshot-path, combine-retry-incident)
end
