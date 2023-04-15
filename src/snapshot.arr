provide: apply-repair, applied, refused, prepare-retries, apply-retries, retry-ready, retry-rejected end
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

data RetryPreparation:
  | retry-ready(jobs :: List<batch.ResourceRequest>, retained :: List<incident.Booking>,
      venues :: List<rooms.Room>, bookings :: List<batch.ResourceBooking>,
      entries :: List<incident.Booking>, deferred :: List<incident.Booking>)
  | retry-rejected(reason :: String)
end

type BookingIds = SD.StringDict<Boolean>

fun index-ids(ids :: List<String>) -> BookingIds:
  initial :: BookingIds = SD.make-string-dict()
  for fold(index from initial, id from ids):
    index.set(id, true)
  end
end

fun booking-ids(entries :: List<incident.Booking>) -> List<String>:
  entries.map(lam(entry :: incident.Booking): entry.id end)
end

fun first-duplicate(ids :: List<String>, seen :: BookingIds) -> Option<String>:
  cases (List) ids:
    | empty => none
    | link(id, rest) =>
      if seen.has-key(id): some(id)
      else: first-duplicate(rest, seen.set(id, true))
      end
  end
end

fun unknown-selection(ids :: List<String>, eligible :: BookingIds) -> Option<String>:
  cases (List) ids:
    | empty => none
    | link(id, rest) =>
      if eligible.has-key(id): unknown-selection(rest, eligible)
      else: some(id)
      end
  end
end

fun retry-jobs(active :: List<incident.Booking>, unplaced :: List<incident.Booking>,
    selected :: BookingIds, catalogue :: List<rooms.Room>,
    outside :: List<batch.ResourceBooking>, closures :: List<incident.RoomClosure>) -> RetryPreparation:
  cases (incident.Preparation) incident.prepare-retry-calendar(active, catalogue, outside, closures):
    | rejected(reason) => retry-rejected(reason)
    | ready(displaced, retained, venues, bookings) =>
      chosen = unplaced.filter(lam(entry :: incident.Booking): selected.has-key(entry.id) end)
      deferred = unplaced.filter(lam(entry :: incident.Booking): not(selected.has-key(entry.id)) end)
      all-jobs :: List<batch.ResourceRequest> = displaced + chosen.map(incident.request-for)
      jobs = all-jobs.sort-by(
        lam(a :: batch.ResourceRequest, b :: batch.ResourceRequest): a.base.id < b.base.id end,
        lam(a :: batch.ResourceRequest, b :: batch.ResourceRequest): a.base.id == b.base.id end)
      ids = jobs.map(lam(job :: batch.ResourceRequest): job.base.id end)
      # Validates input contracts without running search. The temporary
      # all-omitted plan is not exposed and never modifies any reservations.
      cases (verify.Verification) verify.check-feasible(batch.solved(empty, ids, 0), jobs, venues, bookings):
        | failed(reason) => retry-rejected(reason)
        | feasible(_, _) => retry-ready(jobs, retained, venues, bookings, active + chosen, deferred)
      end
  end
end

# Old preferred slots inform ranking but never reserve a room or a kit.
fun prepare-retries(previous :: Projection, ids :: List<String>, catalogue :: List<rooms.Room>,
    outside :: List<batch.ResourceBooking>, closures :: List<incident.RoomClosure>) -> RetryPreparation:
  cases (Projection) previous:
    | refused(reason) => retry-rejected(reason)
    | applied(active, unplaced, _) =>
      all-ids :: List<String> = booking-ids(active) + booking-ids(unplaced)
      if index-ids(all-ids).count() <> all-ids.length():
        retry-rejected("snapshot contains duplicate booking IDs")
      else if is-empty(ids) and is-empty(closures):
        retry-rejected("no room closures or deferred IDs")
      else:
        no-ids :: BookingIds = SD.make-string-dict()
        cases (Option) first-duplicate(ids, no-ids):
          | some(id) => retry-rejected("duplicate retry ID: " + id)
          | none =>
            cases (Option) unknown-selection(ids, index-ids(booking-ids(unplaced))):
              | some(id) => retry-rejected("not a deferred meeting: " + id)
              | none => retry-jobs(active, unplaced, index-ids(ids), catalogue, outside, closures)
            end
        end
      end
  end
end

fun apply-retries(previous :: Projection, ids :: List<String>, catalogue :: List<rooms.Room>,
    outside :: List<batch.ResourceBooking>, closures :: List<incident.RoomClosure>,
    proposal :: batch.Plan) -> Projection:
  cases (RetryPreparation) prepare-retries(previous, ids, catalogue, outside, closures):
    | retry-rejected(reason) => refused(reason)
    | retry-ready(jobs, _, venues, bookings, entries, deferred) =>
      cases (verify.Verification) verify.check-feasible(proposal, jobs, venues, bookings):
        | failed(reason) => refused(reason)
        | feasible(_, shift) =>
          cases (batch.Plan) proposal:
            | solved(placements, omitted, _) =>
              cases (Projection) materialize(entries, placements, omitted, shift):
                | refused(reason) => refused(reason)
                | applied(active, unplaced, _) =>
                  all-deferred :: List<incident.Booking> = unplaced + deferred
                  ordered = all-deferred.sort-by(
                    lam(a :: incident.Booking, b :: incident.Booking): a.id < b.id end,
                    lam(a :: incident.Booking, b :: incident.Booking): a.id == b.id end)
                  applied(active, ordered, shift)
              end
            | else => refused("there is no completed plan to check")
          end
      end
  end
end
