provide *
import file("rooms.arr") as rooms

fun explain-line(entry :: rooms.Assessment) -> String:
  cases (rooms.Assessment) entry:
    | incompatible(room-id, missing-seats, missing-equipment) =>
      seat-note = if missing-seats > 0:
        "short by " + num-to-string(missing-seats) + " seats"
      else: ""
      end
      equipment-note = if is-empty(missing-equipment): ""
      else: "missing equipment: " + missing-equipment.join-str(", ")
      end
      separator = if (seat-note == "") or (equipment-note == ""): "" else: "; " end
      room-id + ": " + seat-note + separator + equipment-note
    | no-opening(room-id) => room-id + ": no opening for the full duration"
    | offered(room-id, start, shift) =>
      room-id + ": available at minute " + num-to-string(start) +
        " (shift " + num-to-string(shift) + ")"
  end
end

fun explain-lines(entries :: List<rooms.Assessment>) -> List<String>:
  entries.map(explain-line)
end
