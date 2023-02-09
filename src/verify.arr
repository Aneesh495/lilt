provide: check-feasible, feasible, failed end
provide-types *

import file("batch.arr") as batch
import file("repair.arr") as repair
import file("rooms.arr") as rooms

data Verification:
  | feasible(placed-count :: Number, total-shift :: Number)
  | failed(reason :: String)
end

data CheckedPlacement:
  | checked(item :: batch.Placement, resources :: List<String>)
end

# Validate data contracts, without asking the solver to find a plan.
fun schedule-error(jobs :: List<batch.ResourceRequest>, catalog :: List<rooms.Room>,
    bookings :: List<batch.ResourceBooking>) -> Option<String>:
  requests = jobs.map(lam(job :: batch.ResourceRequest): job.base end)
  cases (Option) batch.request-error(requests, empty):
    | some(reason) => some(reason)
    | none =>
      cases (Option) rooms.catalog-error(catalog, empty):
        | some(reason) => some(reason)
        | none =>
          cases (Option) batch.resource-error(jobs):
            | some(reason) => some(reason)
            | none => batch.existing-booking-error(bookings)
          end
      end
  end
end

fun placement-error(item :: batch.Placement, job :: batch.ResourceRequest,
    room :: rooms.Room, bookings :: List<batch.ResourceBooking>) -> Option<String>:
  id = item.request-id
  need = job.base.need
  if not(repair.valid-span(repair.span(item.start, item.stop))): some("invalid interval for " + id)
  else if (item.stop - item.start) <> need.duration: some("wrong duration for " + id)
  else if (item.start < need.window.start) or (item.stop > need.window.stop):
    some("outside window for " + id)
  else if room.seats < need.attendees: some("room too small for " + id + ": " + room.id)
  else if not(is-empty(rooms.missing-features(need.equipment, room.equipment))):
    some("room equipment missing for " + id + ": " + room.id)
  else if not(repair.fits(item.start, item.stop, room.blocked)):
    some("fixed room booking conflicts with " + id)
  else if bookings.any(lam(external :: batch.ResourceBooking):
      job.resources.member(external.id) and repair.overlaps(item.start, item.stop, external.blocked)
    end):
    some("fixed equipment booking conflicts with " + id)
  else: none
  end
end

# Compare each pair once. Equal endpoints are adjacent, not overlapping.
fun clash(current :: CheckedPlacement, earlier :: List<CheckedPlacement>) -> Option<String>:
  cases (List) earlier:
    | empty => none
    | link(old, rest) =>
      now = current.item
      prev = old.item
      if (now.start < prev.stop) and (prev.start < now.stop):
        if now.room-id == prev.room-id:
          some("room overlap for " + now.request-id + " with " + prev.request-id)
        else if current.resources.any(lam(id :: String): old.resources.member(id) end):
          some("equipment overlap for " + now.request-id + " with " + prev.request-id)
        else: clash(current, rest)
        end
      else: clash(current, rest)
      end
  end
end

fun check-omissions(todo :: List<String>, known :: List<String>, seen :: List<String>,
    count :: Number, shift :: Number, reported :: Number) -> Verification:
  cases (List) todo:
    | empty =>
      missing = known.filter(lam(id :: String): not(seen.member(id)) end)
      cases (List) missing:
        | link(id, _rest) => failed("missing request: " + id)
        | empty =>
          if shift == reported: feasible(count, shift)
          else: failed("reported shift does not match placements")
          end
      end
    | link(id, rest) =>
      if seen.member(id): failed("duplicate request: " + id)
      else if not(known.member(id)): failed("unknown request: " + id)
      else: check-omissions(rest, known, link(id, seen), count, shift, reported)
      end
  end
end

fun check-placements(todo :: List<batch.Placement>, omitted :: List<String>,
    jobs :: List<batch.ResourceRequest>, catalog :: List<rooms.Room>,
    bookings :: List<batch.ResourceBooking>, checked-items :: List<CheckedPlacement>,
    seen :: List<String>, shift :: Number, reported :: Number) -> Verification:
  cases (List) todo:
    | empty =>
      ids = jobs.map(lam(job :: batch.ResourceRequest): job.base.id end)
      check-omissions(omitted, ids, seen, checked-items.length(), shift, reported)
    | link(item, rest) =>
      id = item.request-id
      if seen.member(id): failed("duplicate request: " + id)
      else:
        matching-jobs = jobs.filter(lam(job :: batch.ResourceRequest): job.base.id == id end)
        cases (List) matching-jobs:
          | empty => failed("unknown request: " + id)
          | link(job, _other-job) =>
            matching-rooms = catalog.filter(lam(room :: rooms.Room): room.id == item.room-id end)
            cases (List) matching-rooms:
              | empty => failed("unknown room for " + id + ": " + item.room-id)
              | link(room, _other-room) =>
                cases (Option) placement-error(item, job, room, bookings):
                  | some(reason) => failed(reason)
                  | none =>
                    current = checked(item, job.resources)
                    cases (Option) clash(current, checked-items):
                      | some(reason) => failed(reason)
                      | none =>
                        check-placements(rest, omitted, jobs, catalog, bookings,
                          link(current, checked-items), link(id, seen),
                          shift + num-abs(item.start - job.base.need.preferred), reported)
                    end
                end
            end
        end
      end
  end
end

# Deliberately does not use search, choice enumeration, or optimality claims.
fun check-feasible(plan :: batch.Plan, jobs :: List<batch.ResourceRequest>,
    catalog :: List<rooms.Room>, bookings :: List<batch.ResourceBooking>) -> Verification:
  cases (batch.Plan) plan:
    | solved(placed, omitted, shift) =>
      cases (Option) schedule-error(jobs, catalog, bookings):
        | some(reason) => failed("invalid schedule: " + reason)
        | none => check-placements(placed, omitted, jobs, catalog, bookings, empty, empty, 0, shift)
      end
    | else => failed("there is no completed plan to check")
  end
end
