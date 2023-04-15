provide: booked, ready, rejected, room-closure, prepare-room-closure, prepare-room-closures, prepare-retry-calendar, request-for end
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

data RoomClosure:
  | room-closure(room-id :: String, interval :: repair.Interval)
end

data VenueClosures:
  | closure-calendar(venue :: rooms.Room, outages :: List<repair.Interval>)
end

data Partition:
  | partitioned(requests :: List<batch.ResourceRequest>, kept :: List<Booking>)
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

# Feed a sorted stream into a union with a single active interval. Adjacent
# half-open closures have no usable gap, so coalescing them is lossless.
fun collect-union(current :: repair.Interval, remaining :: List<repair.Interval>,
    finished :: List<repair.Interval>) -> List<repair.Interval>:
  cases (List) remaining:
    | empty => link(current, finished).reverse()
    | link(next, rest) =>
      if next.start <= current.stop:
        collect-union(repair.span(current.start, num-max(current.stop, next.stop)), rest, finished)
      else:
        collect-union(next, rest, link(current, finished))
      end
  end
end

fun outages-for(room :: rooms.Room, closures :: List<RoomClosure>) -> VenueClosures:
  intervals = closures.filter(lam(closure :: RoomClosure): closure.room-id == room.id end)
    .map(lam(closure :: RoomClosure): closure.interval end)
    .sort-by(lam(a :: repair.Interval, b :: repair.Interval): a.start < b.start end,
      lam(a :: repair.Interval, b :: repair.Interval): a.start == b.start end)
  cases (List) intervals:
    | empty => closure-calendar(room, empty)
    | link(first, rest) => closure-calendar(room, collect-union(first, rest, empty))
  end
end

# Each booking enters exactly one side, even if several closures hit it.
fun partition-timetable(entries :: List<Booking>, calendars :: List<VenueClosures>,
    requests :: List<batch.ResourceRequest>, kept :: List<Booking>) -> Partition:
  cases (List) entries:
    | empty => partitioned(requests.reverse(), kept.reverse())
    | link(entry, rest) =>
      displaced = calendars.any(lam(calendar :: VenueClosures):
        (entry.room-id == calendar.venue.id) and
          not(repair.fits(entry.slot.start, entry.slot.stop, calendar.outages))
      end)
      if displaced: partition-timetable(rest, calendars, link(request-for(entry), requests), kept)
      else: partition-timetable(rest, calendars, requests, link(entry, kept))
      end
  end
end

fun reserve(calendar :: VenueClosures, retained :: List<Booking>) -> rooms.Room:
  room = calendar.venue
  kept-slots = retained.filter(lam(entry :: Booking): entry.room-id == room.id end)
      .map(lam(entry :: Booking): entry.slot end)
  rooms.venue(room.id, room.seats, room.equipment, room.blocked + calendar.outages + kept-slots)
end

fun held-equipment(entries :: List<Booking>) -> List<batch.ResourceBooking>:
  cases (List) entries:
    | empty => empty
    | link(entry, rest) =>
      entry.resources.map(lam(id :: String): batch.resource-booking(id, entry.slot) end) +
        held-equipment(rest)
  end
end

fun prepare-room-closures(timetable :: List<Booking>, catalogue :: List<rooms.Room>,
    bookings :: List<batch.ResourceBooking>, closures :: List<RoomClosure>) -> Preparation:
  if is-empty(closures): rejected("no room closures")
  else: prepare-retry-calendar(timetable, catalogue, bookings, closures)
  end
end

# Retry callers may have no new closure. They still need baseline validation
# and the same reservations as any other repair. The independent verifier
# prevents invalid source allocations being silently treated as capacity.
fun prepare-retry-calendar(timetable :: List<Booking>, catalogue :: List<rooms.Room>,
    bookings :: List<batch.ResourceBooking>, closures :: List<RoomClosure>) -> Preparation:
  if closures.any(lam(c :: RoomClosure): not(repair.valid-span(c.interval)) end):
    rejected("invalid closure interval")
  else:
    unknown = closures.filter(lam(c :: RoomClosure):
      not(catalogue.any(lam(room :: rooms.Room): room.id == c.room-id end))
    end).map(lam(c :: RoomClosure): c.room-id end)
      .sort-by(lam(a :: String, b :: String): a < b end, lam(a :: String, b :: String): a == b end)
    cases (List) unknown:
      | link(first, _) => rejected("unknown closed room: " + first)
      | empty =>
        ordered = timetable.sort-by(lam(a :: Booking, b :: Booking): a.id < b.id end,
          lam(a :: Booking, b :: Booking): a.id == b.id end)
        venues = catalogue.sort-by(lam(a :: rooms.Room, b :: rooms.Room): a.id < b.id end,
          lam(a :: rooms.Room, b :: rooms.Room): a.id == b.id end)
        base-plan = batch.solved(ordered.map(placement-for), empty, 0)
        cases (verify.Verification) verify.check-feasible(base-plan, ordered.map(request-for),
            venues, bookings):
          | failed(reason) => rejected("invalid timetable: " + reason)
          | feasible(_, _) =>
            calendars = venues.map(lam(room :: rooms.Room): outages-for(room, closures) end)
            separated = partition-timetable(ordered, calendars, empty, empty)
            ready(separated.requests, separated.kept,
              calendars.map(lam(calendar :: VenueClosures): reserve(calendar, separated.kept) end),
              bookings + held-equipment(separated.kept))
        end
    end
  end
end

fun prepare-room-closure(timetable :: List<Booking>, catalogue :: List<rooms.Room>,
    bookings :: List<batch.ResourceBooking>, closed :: String, interval :: repair.Interval) -> Preparation:
  prepare-room-closures(timetable, catalogue, bookings, [list: room-closure(closed, interval)])
end
