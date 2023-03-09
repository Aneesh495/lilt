provide: apply-repair, applied, refused end
provide-types *

import string-dict as SD
import file("repair.arr") as repair
import file("rooms.arr") as rooms
import file("batch.arr") as batch
import file("incident.arr") as incident
import file("verify.arr") as verify

# Unplaced entries are original request records, not live room reservations.
data Projection:
  | applied(bookings :: List<incident.Booking>, unplaced :: List<incident.Booking>,
      total-shift :: Number)
  | refused(reason :: String)
end

data Action:
  | move-to(placement :: batch.Placement)
  | leave-unplaced
end

fun place(entry :: incident.Booking, placement :: batch.Placement) -> incident.Booking:
  incident.booked(entry.id, placement.room-id, repair.span(placement.start, placement.stop),
    entry.window, entry.attendees, entry.equipment, entry.resources)
end

fun emit(entries :: List<incident.Booking>, actions :: SD.StringDict<Action>,
    active :: List<incident.Booking>, remaining :: List<incident.Booking>,
    shift :: Number) -> Projection:
  cases (List) entries:
    | empty => applied(active.reverse(), remaining.reverse(), shift)
    | link(entry, rest) =>
      cases (Option) actions.get(entry.id):
        | none => emit(rest, actions, link(entry, active), remaining, shift)
        | some(action) =>
          cases (Action) action:
            | leave-unplaced => emit(rest, actions, active, link(entry, remaining), shift)
            | move-to(placement) =>
              emit(rest, actions, link(place(entry, placement), active), remaining, shift)
          end
      end
  end
end

fun materialize(timetable :: List<incident.Booking>, placements :: List<batch.Placement>,
    omitted :: List<String>, shift :: Number) -> Projection:
  none-planned :: SD.StringDict<Action> = SD.make-string-dict()
  moved = for fold(index from none-planned, p from placements):
    index.set(p.request-id, move-to(p))
  end
  actions = for fold(index from moved, id from omitted):
    index.set(id, leave-unplaced)
  end
  ordered = timetable.sort-by(lam(a :: incident.Booking, b :: incident.Booking): a.id < b.id end,
    lam(a :: incident.Booking, b :: incident.Booking): a.id == b.id end)
  emit(ordered, actions, empty, empty, shift)
end

# Derive the accepted partition and fix the original constraints before
# using a placement as a booking. No search, writes or shared state.
fun apply-repair(timetable :: List<incident.Booking>, catalogue :: List<rooms.Room>,
    outside :: List<batch.ResourceBooking>, closures :: List<incident.RoomClosure>,
    proposal :: batch.Plan) -> Projection:
  cases (incident.Preparation) incident.prepare-room-closures(timetable, catalogue, outside, closures):
    | rejected(reason) => refused(reason)
    | ready(jobs, _retained, venues, held) =>
      cases (verify.Verification) verify.check-feasible(proposal, jobs, venues, held):
        | failed(reason) => refused(reason)
        | feasible(_count, shift) =>
          cases (batch.Plan) proposal:
            | solved(placements, omitted, _claimed-shift) => materialize(timetable, placements, omitted, shift)
            | else => refused("there is no completed plan to check")
          end
      end
  end
end
