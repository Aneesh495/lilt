provide *
provide-types *

import file("repair.arr") as repair
import file("gaps.arr") as gaps

data Room:
  | venue(id :: String, seats :: Number, equipment :: List<String>,
      blocked :: List<repair.Interval>)
end

data Meeting:
  | meeting(window :: repair.Interval, duration :: Number, preferred :: Number,
      attendees :: Number, equipment :: List<String>)
end

data Allocation:
  | assigned(room-id :: String, start :: Number)
  | no-compatible-slot
  | invalid-plan(reason :: String)
end

fun positive-integer(value :: Number) -> Boolean:
  num-is-integer(value) and (value > 0)
end

fun equipment-matches(required :: List<String>, provided :: List<String>) -> Boolean:
  cases (List) required:
    | empty => true
    | link(feature, rest) => provided.member(feature) and equipment-matches(rest, provided)
  end
end

# Duplicate IDs cannot be ranked meaningfully because returned allocations
# refer to the physical room by ID. An invalid catalogue is not no capacity.
fun catalog-error(rooms :: List<Room>, seen :: List<String>) -> Option<String>:
  cases (List) rooms:
    | empty => none
    | link(current, rest) =>
      if string-length(current.id) == 0: some("room ID must not be empty")
      else if seen.member(current.id): some("duplicate room ID: " + current.id)
      else if not(positive-integer(current.seats)): some("invalid capacity: " + current.id)
      else if not(repair.valid-blocks(current.blocked)):
        some("invalid reservation: " + current.id)
      else: catalog-error(rest, link(current.id, seen))
      end
  end
end

# Compare the full stable key: shift, start, then room ID. Never depend on
# the input order, which may be an artefact of JSON or a database query.
fun keep-better(room-id :: String, start :: Number, preferred :: Number,
    best :: Allocation) -> Allocation:
  cases (Allocation) best:
    | assigned(previous-id, previous-start) =>
      distance = num-abs(start - preferred)
      previous-distance = num-abs(previous-start - preferred)
      if (distance < previous-distance) or
          ((distance == previous-distance) and
            ((start < previous-start) or
              ((start == previous-start) and (room-id < previous-id)))):
        assigned(room-id, start)
      else: best
      end
    | else => assigned(room-id, start)
  end
end

fun search(need :: Meeting, rooms :: List<Room>, best :: Allocation) -> Allocation:
  cases (List) rooms:
    | empty => best
    | link(current, rest) =>
      if (current.seats >= need.attendees) and equipment-matches(need.equipment, current.equipment):
        candidate = gaps.propose-fast(need.window, need.duration, need.preferred, current.blocked)
        cases (repair.Repair) candidate:
          | placed(start) => search(need, rest, keep-better(current.id, start, need.preferred, best))
          | no-capacity => search(need, rest, best)
          | invalid-input(reason) => invalid-plan(reason)
        end
      else: search(need, rest, best)
      end
  end
end

fun allocate(need :: Meeting, rooms :: List<Room>) -> Allocation:
  if not(positive-integer(need.attendees)): invalid-plan("attendees must be a positive whole number")
  else:
    cases (Option) repair.input-error(need.window, need.duration, need.preferred, empty):
      | some(reason) => invalid-plan(reason)
      | none =>
        cases (Option) catalog-error(rooms, empty):
          | some(reason) => invalid-plan(reason)
          | none => search(need, rooms, no-compatible-slot)
        end
    end
  end
end
