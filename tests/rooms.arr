import file("../src/repair.arr") as repair
import file("../src/rooms.arr") as rooms

day = repair.span(0, 60)
need = rooms.meeting(day, 10, 30, 24, [list: "projector"])
amber = rooms.venue("Amber", 24, [list: "projector"], [list:])
bay = rooms.venue("Bay", 18, [list: "projector"], [list:])
cedar = rooms.venue("Cedar", 38, [list: "whiteboard"], [list:])
dune = rooms.venue("Dune", 30, [list: "projector"], [list:])
late = rooms.venue("A-Late", 30, [list: "projector"], [list: repair.span(0, 40)])
early = rooms.venue("Z-Early", 30, [list: "projector"], [list: repair.span(30, 60)])

check "compatibility, catalogue errors, and stable allocation":
  rooms.allocate(need, [list: bay, cedar, amber]) is rooms.assigned("Amber", 30)
  rooms.allocate(need, [list: bay, cedar]) is rooms.no-compatible-slot
  rooms.allocate(need, [list: dune, amber]) is rooms.assigned("Amber", 30)
  rooms.allocate(need, [list: amber, dune]) is rooms.assigned("Amber", 30)
  rooms.allocate(need, [list: late, early]) is rooms.assigned("Z-Early", 20)
  rooms.allocate(need, [list: early, late]) is rooms.assigned("Z-Early", 20)
  rooms.allocate(need, [list: amber, amber]) is rooms.invalid-plan("duplicate room ID: Amber")
  rooms.allocate(rooms.meeting(day, 10, 30, 0, [list:]), [list: amber]) is
    rooms.invalid-plan("attendees must be a positive whole number")
  rooms.allocate(need, [list: rooms.venue("Broken", 30, [list:],
    [list: repair.span(30, 30)])]) is rooms.invalid-plan("invalid reservation: Broken")
  rooms.allocate(need, [list:]) is rooms.no-compatible-slot
end

trace-need = rooms.meeting(day, 10, 30, 24, [list: "screen", "projector", "screen"])
trace-rooms = [list:
  rooms.venue("Zulu", 40, [list: "screen", "projector"], [list: repair.span(25, 40)]),
  rooms.venue("Lobby", 10, [list:], [list:]),
  rooms.venue("Booked", 40, [list: "screen", "projector"], [list: day]),
  rooms.venue("Atlas", 24, [list: "screen", "projector"], [list:])]
trace = rooms.explain(trace-need, trace-rooms)
expected = [list:
  rooms.offered("Atlas", 30, 0),
  rooms.no-opening("Booked"),
  rooms.incompatible("Lobby", 14, [list: "projector", "screen"]),
  rooms.offered("Zulu", 40, 10)]

check "complete and canonical decision trace":
  trace.allocation is rooms.assigned("Atlas", 30)
  trace.assessments is expected
  rooms.explain(trace-need, trace-rooms.reverse()) is trace
  rooms.allocate(trace-need, trace-rooms) is trace.allocation
  rooms.explain(trace-need, [list: amber, amber]) is
    rooms.decision(rooms.invalid-plan("duplicate room ID: Amber"), [list:])
  rooms.explain(trace-need, [list:]) is rooms.decision(rooms.no-compatible-slot, [list:])
end
