import file("../src/repair.arr") as repair

# Minutes after 09:00. The replacement room is busy until 10:05 and is
# booked again at 10:35. The displaced workshop needs 30 minutes.
workshop = repair.propose(
  repair.span(60, 120), 30, 60,
  [list: repair.span(45, 65), repair.span(95, 120)])

cases (repair.Repair) workshop:
  | placed(start) => print("Workshop starts " + num-to-string(start) + " minutes after 09:00")
  | no-capacity => print("No room available for the full workshop")
  | invalid-input(reason) => print("Cannot plan: " + reason)
end

check "move a workshop into the only 30-minute opening":
  workshop is repair.placed(65)
end
