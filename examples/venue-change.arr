import file("../src/repair.arr") as repair
import file("../src/rooms.arr") as rooms

# A workshop for 24 needs a projector. Only Alder and Maple can host it.
# Alder is open at 10:05. Maple has a booking until 10:20.
workshop = rooms.meeting(repair.span(60, 120), 30, 60, 24, [list: "projector"])
catalog = [list:
  rooms.venue("Maple", 40, [list: "projector"], [list: repair.span(60, 80)]),
  rooms.venue("Oak", 18, [list: "projector"], [list:]),
  rooms.venue("Alder", 24, [list: "projector"],
    [list: repair.span(45, 65), repair.span(95, 120)]),
  rooms.venue("Birch", 32, [list: "whiteboard"], [list:])]

recommendation = rooms.allocate(workshop, catalog)
cases (rooms.Allocation) recommendation:
  | assigned(room-id, start) =>
    print("Workshop: " + room-id + ", minute " + num-to-string(start) + " after 09:00")
  | no-compatible-slot => print("No compatible room has a complete opening")
  | invalid-plan(reason) => print("Cannot plan: " + reason)
end

check "recover the workshop without disturbing other bookings":
  recommendation is rooms.assigned("Alder", 65)
end
