import file("../src/input.arr") as input
import file("../src/rooms.arr") as rooms
import either as E

fun allocation(text :: String) -> E.Either<String, rooms.Allocation>:
  cases (E.Either) input.parse-plan(text):
    | left(problem) => E.left(problem)
    | right(plan) => E.right(rooms.allocate(plan.meeting, plan.catalogue))
  end
end

meeting = '"meeting":{"window":{"start":0,"stop":100},"duration":30,"preferred":20,"attendees":10,"equipment":["screen"]}'
room = '{"id":"Iris","seats":12,"equipment":["screen"],"blocked":[{"start":0,"stop":30}]}'
fun schedule(need :: String, catalogue :: String) -> String:
  '{"version":1,' + need + ',"rooms":' + catalogue + '}'
end

check "read a versioned plan and apply normal interval and feature constraints":
  allocation(schedule(meeting, "[" + room + "]")) is E.right(rooms.assigned("Iris", 30))
  allocation(schedule(meeting, "[]")) is E.right(rooms.no-compatible-slot)
  allocation(schedule(meeting, "[" + room + "," + room + "]")) is
    E.right(rooms.invalid-plan("duplicate room ID: Iris"))
end

check "reject invalid wire values without suggesting a room":
  allocation("{") is E.left("invalid JSON")
  allocation("null") is E.left("$ must be an object")
  allocation("{}") is E.left("$.version is required")
  allocation('{"version":2}') is E.left("unsupported schedule version: 2")
  allocation('{"version":"1"}') is E.left("$.version must be a bounded whole number")
  allocation(schedule(meeting, "{}")) is E.left("$.rooms must be an array")
  allocation(schedule(meeting, '[{"id":"Iris"}]')) is E.left("$.rooms[0].seats is required")
  allocation(schedule(meeting, '[{"id":"","seats":12}]')) is E.left("$.rooms[0].id must not be empty")
  allocation(schedule(meeting, "[" + string-replace(room, '"screen"', 'false') + "]")) is
    E.left("$.rooms[0].equipment[0] must be a string")
  allocation(schedule(string-replace(meeting, '"duration":30', '"duration":30.5'), "[]")) is
    E.left("$.meeting.duration must be a bounded whole number")
  allocation(schedule(string-replace(meeting, '"duration":30', '"duration":2147483648'), "[]")) is
    E.left("$.meeting.duration must be a bounded whole number")
  allocation(schedule(meeting, "[" + string-replace(room, '"stop":30', '"until":30') + "]")) is
    E.left("$.rooms[0].blocked[0].stop is required")
end

fun file-allocation(path :: String) -> E.Either<String, rooms.Allocation>:
  cases (E.Either) input.load-plan(path):
    | left(problem) => E.left(problem)
    | right(plan) => E.right(rooms.allocate(plan.meeting, plan.catalogue))
  end
end

check "read the example from disk and distinguish I/O and syntax failures":
  file-allocation("examples/venue-change.json") is E.right(rooms.assigned("Alder", 65))
  file-allocation("tests/fixtures/truncated.json") is E.left("invalid JSON")
  file-allocation("tests/fixtures/no-such-file.json") is
    E.left("unable to read schedule: tests/fixtures/no-such-file.json")
end
