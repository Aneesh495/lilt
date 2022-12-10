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

data Assessment:
  | incompatible(room-id :: String, missing-seats :: Number, missing-equipment :: List<String>)
  | no-opening(room-id :: String)
  | offered(room-id :: String, start :: Number, shift :: Number)
end

data Decision:
  | decision(allocation :: Allocation, assessments :: List<Assessment>)
end

fun positive-integer(value :: Number) -> Boolean:
  num-is-integer(value) and (value > 0)
end

fun unique-sorted(words :: List<String>, seen :: List<String>) -> List<String>:
  cases (List) words:
    | empty => seen.reverse()
    | link(word, rest) =>
      cases (List) seen:
        | empty => unique-sorted(rest, link(word, seen))
        | link(previous, earlier) =>
          if previous == word: unique-sorted(rest, seen)
          else: unique-sorted(rest, link(word, seen))
          end
      end
  end
end

fun missing-features(required :: List<String>, provided :: List<String>) -> List<String>:
  missing = required.filter(lam(feature): not(provided.member(feature)) end)
  unique-sorted(missing.sort(), empty)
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

# Build the trace in the same pass that ranks feasible offers. Invalid
# input never produces a partial trace that looks like a valid decision.
fun search(need :: Meeting, rooms :: List<Room>, best :: Allocation,
    reversed :: List<Assessment>) -> Decision:
  cases (List) rooms:
    | empty => decision(best, reversed.reverse())
    | link(current, rest) =>
      short-by = num-max(0, need.attendees - current.seats)
      missing = missing-features(need.equipment, current.equipment)
      if (short-by > 0) or not(is-empty(missing)):
        search(need, rest, best, link(incompatible(current.id, short-by, missing), reversed))
      else:
        candidate = gaps.propose-fast(need.window, need.duration, need.preferred, current.blocked)
        cases (repair.Repair) candidate:
          | placed(start) =>
            better = keep-better(current.id, start, need.preferred, best)
            assessment = offered(current.id, start, num-abs(start - need.preferred))
            search(need, rest, better, link(assessment, reversed))
          | no-capacity => search(need, rest, best, link(no-opening(current.id), reversed))
          | invalid-input(reason) => decision(invalid-plan(reason), empty)
        end
      end
  end
end

fun explain(need :: Meeting, rooms :: List<Room>) -> Decision:
  if not(positive-integer(need.attendees)):
    decision(invalid-plan("attendees must be a positive whole number"), empty)
  else:
    cases (Option) repair.input-error(need.window, need.duration, need.preferred, empty):
      | some(reason) => decision(invalid-plan(reason), empty)
      | none =>
        cases (Option) catalog-error(rooms, empty):
          | some(reason) => decision(invalid-plan(reason), empty)
          | none =>
            by-id = rooms.sort-by(lam(a :: Room, b :: Room): a.id < b.id end,
              lam(a :: Room, b :: Room): a.id == b.id end)
            search(need, by-id, no-compatible-slot, empty)
        end
    end
  end
end

fun allocate(need :: Meeting, rooms :: List<Room>) -> Allocation:
  explain(need, rooms).allocation
end
