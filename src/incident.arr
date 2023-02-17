provide: booked, ready, rejected, prepare-room-closure end
provide-types *

import file("repair.arr") as repair
import file("rooms.arr") as rooms
import file("batch.arr") as batch
import file("verify.arr") as verify

# Slot is the actual allocated time. Window bounds a possible replacement.
data Booking:
  | booked(id :: String, room-id :: String, slot :: repair.Interval, window :: repair.Interval,
      attendees :: Number, equipment :: List<String>, resources :: List<String>)
end

data Preparation:
  | ready(jobs :: List<batch.ResourceRequest>, retained :: List<Booking>,
      catalogue :: List<rooms.Room>, equipment-bookings :: List<batch.ResourceBooking>)
  | rejected(reason :: String)
end

fun request-for(entry :: Booking) -> batch.ResourceRequest:
  need = rooms.meeting(entry.window, entry.slot.stop - entry.slot.start,
    entry.slot.start, entry.attendees, entry.equipment)
  batch.resource-request(batch.request(entry.id, need), entry.resources)
end

fun placement-for(entry :: Booking) -> batch.Placement:
  batch.scheduled(entry.id, entry.room-id, entry.slot.start, entry.slot.stop)
end

fun reserve(room :: rooms.Room, closed :: String, interval :: repair.Interval,
    retained :: List<Booking>) -> rooms.Room:
  outage = if room.id == closed: [list: interval] else: empty end
  kept-slots = retained.filter(lam(entry :: Booking): entry.room-id == room.id end)
      .map(lam(entry :: Booking): entry.slot end)
  rooms.venue(room.id, room.seats, room.equipment, room.blocked + outage + kept-slots)
end

fun held-equipment(entries :: List<Booking>) -> List<batch.ResourceBooking>:
  cases (List) entries:
    | empty => empty
    | link(entry, rest) =>
      entry.resources.map(lam(id :: String): batch.resource-booking(id, entry.slot) end) +
        held-equipment(rest)
  end
end

# The independent verifier checks the baseline before it is partitioned.
# It prevents invalid source allocations being silently treated as capacity.
fun prepare-room-closure(timetable :: List<Booking>, catalogue :: List<rooms.Room>,
    bookings :: List<batch.ResourceBooking>, closed :: String, interval :: repair.Interval) -> Preparation:
  if not(repair.valid-span(interval)): rejected("invalid closure interval")
  else if not(catalogue.any(lam(room :: rooms.Room): room.id == closed end)):
    rejected("unknown closed room: " + closed)
  else:
    ordered = timetable.sort-by(lam(a :: Booking, b :: Booking): a.id < b.id end,
      lam(a :: Booking, b :: Booking): a.id == b.id end)
    venues = catalogue.sort-by(lam(a :: rooms.Room, b :: rooms.Room): a.id < b.id end,
      lam(a :: rooms.Room, b :: rooms.Room): a.id == b.id end)
    base-plan = batch.solved(ordered.map(placement-for), empty, 0)
    cases (verify.Verification) verify.check-feasible(base-plan, ordered.map(request-for),
        venues, bookings):
      | failed(reason) => rejected("invalid timetable: " + reason)
      | feasible(_, _) =>
        fun displaced(entry :: Booking) -> Boolean:
          (entry.room-id == closed) and repair.overlaps(entry.slot.start, entry.slot.stop, interval)
        end
        kept = ordered.filter(lam(entry :: Booking): not(displaced(entry)) end)
        ready(ordered.filter(displaced).map(request-for), kept,
          venues.map(lam(room :: rooms.Room): reserve(room, closed, interval, kept) end),
          bookings + held-equipment(kept))
    end
  end
end
