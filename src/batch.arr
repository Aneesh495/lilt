provide *
provide-types *

import file("repair.arr") as repair
import file("rooms.arr") as rooms

data Request:
  | request(id :: String, need :: rooms.Meeting)
end

data Placement:
  | scheduled(request-id :: String, room-id :: String, start :: Number, stop :: Number)
end

data Plan:
  | solved(placements :: List<Placement>, unplaced :: List<String>, total-shift :: Number)
  | search-limit
  | invalid-batch(reason :: String)
end

data Choices:
  | choices(id :: String, preferred :: Number, options :: List<Placement>)
end

data Best:
  | best(placed :: List<Placement>, dropped :: List<String>, count :: Number, shift :: Number)
end

fun request-error(requests :: List<Request>, seen :: List<String>) -> Option<String>:
  cases (List) requests:
    | empty => none
    | link(job, rest) =>
      if string-length(job.id) == 0: some("request ID must not be empty")
      else if seen.member(job.id): some("duplicate request ID: " + job.id)
      else if not(rooms.positive-integer(job.need.attendees)):
        some("invalid attendees: " + job.id)
      else:
        cases (Option) repair.input-error(job.need.window, job.need.duration,
            job.need.preferred, empty):
          | some(reason) => some(job.id + ": " + reason)
          | none => request-error(rest, link(job.id, seen))
        end
      end
  end
end

fun compatible(job :: Request, room :: rooms.Room) -> Boolean:
  (job.need.attendees <= room.seats) and
    is-empty(rooms.missing-features(job.need.equipment, room.equipment))
end

fun enumerate-room(job :: Request, room :: rooms.Room, minute :: Number,
    acc :: List<Placement>) -> List<Placement>:
  stop = minute + job.need.duration
  if stop > job.need.window.stop: acc
  else if repair.fits(minute, stop, room.blocked):
    enumerate-room(job, room, minute + 1,
      link(scheduled(job.id, room.id, minute, stop), acc))
  else: enumerate-room(job, room, minute + 1, acc)
  end
end

fun alternatives(job :: Request, catalog :: List<rooms.Room>) -> Choices:
  all = catalog.foldl(lam(room :: rooms.Room, acc :: List<Placement>):
    if compatible(job, room): enumerate-room(job, room, job.need.window.start, acc)
    else: acc
    end
  end, empty)
  choices(job.id, job.need.preferred,
    all.sort-by(lam(a :: Placement, b :: Placement):
      (a.start < b.start) or ((a.start == b.start) and (a.room-id < b.room-id))
    end, lam(a :: Placement, b :: Placement):
      (a.start == b.start) and (a.room-id == b.room-id)
    end))
end

fun collides(candidate :: Placement, placed :: List<Placement>) -> Boolean:
  placed.any(lam(item :: Placement):
    (candidate.room-id == item.room-id) and
      repair.overlaps(candidate.start, candidate.stop, repair.span(item.start, item.stop))
  end)
end

# Number of unrestricted leaf choices is an upper bound, including skip.
# Preflight keeps an unfinished search distinct from a certified result.
fun within-limit(pending :: List<Choices>, leaves :: Number,
    limit :: Number) -> Boolean:
  if leaves > limit: false
  else:
    cases (List) pending:
      | empty => true
      | link(job, rest) => within-limit(rest, leaves * (job.options.length() + 1), limit)
    end
  end
end

fun improve(current :: Best, incumbent :: Best) -> Best:
  if (current.count > incumbent.count) or
      ((current.count == incumbent.count) and (current.shift < incumbent.shift)):
    current
  else: incumbent
  end
end

fun explore(pending :: List<Choices>, current :: Best, incumbent :: Best) -> Best:
  cases (List) pending:
    | empty => improve(current, incumbent)
    | link(job, rest) =>
      slot-best = job.options.foldl(lam(option :: Placement, found :: Best):
        if collides(option, current.placed): found
        else:
          explore(rest, best(link(option, current.placed), current.dropped,
            current.count + 1, current.shift + num-abs(option.start - job.preferred)), found)
        end
      end, incumbent)
      explore(rest, best(current.placed, link(job.id, current.dropped),
        current.count, current.shift), slot-best)
  end
end

fun plan(requests :: List<Request>, catalog :: List<rooms.Room>, limit :: Number) -> Plan:
  if not(rooms.positive-integer(limit)) or (limit > 100000):
    invalid-batch("search limit must be between 1 and 100000")
  else if (requests.length() > 8) or (catalog.length() > 8):
    invalid-batch("batch supports at most 8 requests and 8 rooms")
  else:
    cases (Option) request-error(requests, empty):
      | some(reason) => invalid-batch(reason)
      | none =>
        cases (Option) rooms.catalog-error(catalog, empty):
          | some(reason) => invalid-batch(reason)
          | none =>
            sorted = requests.sort-by(lam(a :: Request, b :: Request): a.id < b.id end,
              lam(a :: Request, b :: Request): a.id == b.id end)
            pending = sorted.map(lam(job :: Request): alternatives(job, catalog) end)
            if within-limit(pending, 1, limit):
              found = explore(pending, best(empty, empty, 0, 0), best(empty, empty, -1, 0))
              solved(found.placed.reverse(), found.dropped.reverse(), found.shift)
            else: search-limit
            end
        end
    end
  end
end
