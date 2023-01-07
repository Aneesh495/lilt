import cmdline-lib as cli
import either as E
import lilt-native as native
import file("../src/input.arr") as input
import file("../src/rooms.arr") as rooms
import file("../src/batch.arr") as batch
import file("../src/report.arr") as report

usage = "Usage: lilt plan SCHEDULE.json\n       lilt plan-batch BATCH.json\n       lilt plan-batch-pruned BATCH.json"

fun fail(reason :: String) block:
  print-error("lilt: " + reason + "\n")
  native.quit(2)
end

fun show-assessments(decision :: rooms.Decision) block:
  for each(line from report.explain-lines(decision.assessments)):
    print(line + "\n")
  end
end


fun run-plan(path :: String) block:
  cases (E.Either) input.load-plan(path):
    | left(problem) => fail(problem)
    | right(plan) =>
      decision = rooms.explain(plan.meeting, plan.catalogue)
      cases (rooms.Allocation) decision.allocation:
        | assigned(room-id, start) => block:
          print("Assigned: " + room-id + " at minute " + num-to-string(start) + "\n")
          show-assessments(decision)
          native.quit(0)
        end
        | no-compatible-slot => block:
          print("No compatible room has a complete opening\n")
          show-assessments(decision)
          native.quit(3)
        end
        | invalid-plan(reason) => fail("invalid schedule: " + reason)
      end
  end
end

fun show-batch(plan :: batch.Plan, limit-name :: String) block:
  cases (batch.Plan) plan:
    | solved(placed, unplaced, shift) => block:
      for each(item from placed):
        print("Assigned " + to-repr(item.request-id) + ": " + to-repr(item.room-id) +
          " [" + num-to-string(item.start) + ", " + num-to-string(item.stop) + ")\n")
      end
      for each(id from unplaced):
        print("Unplaced: " + to-repr(id) + "\n")
      end
      print("Total shift: " + num-to-string(shift) + " minutes\n")
      native.quit(if is-empty(unplaced): 0 else: 3 end)
    end
    | search-limit => block:
      print-error("lilt: " + limit-name + " exceeded; no optimal plan is certified\n")
      native.quit(4)
    end
    | invalid-batch(reason) => fail("invalid schedule: " + reason)
  end
end

fun run-batch(path :: String) block:
  cases (E.Either) input.load-batch(path):
    | left(problem) => fail(problem)
    | right(plan) =>
      show-batch(batch.plan(plan.requests, plan.catalogue, plan.search-limit), "search limit")
  end
end

fun run-pruned-batch(path :: String) block:
  cases (E.Either) input.load-pruned-batch(path):
    | left(problem) => fail(problem)
    | right(plan) =>
      show-batch(batch.plan-pruned(plan.requests, plan.catalogue, plan.search-limit), "state limit")
  end
end

fun run-file(command :: String, path :: String) block:
  is-regular = cases (E.Either) native.attempt(lam(): native.regular-file(path) end):
    | left(value) => value
    | right(error) => false
  end
  if not(is-regular): fail("not a readable regular file: " + path)
  else if command == "plan": run-plan(path)
  else if command == "plan-batch": run-batch(path)
  else: run-pruned-batch(path)
  end
end

args = cases (List) cli.command-line-arguments():
  | link(program, user-args) => user-args
  | empty => empty
end
cases (List) args:
  | link(command, rest) =>
    ask:
      | (command == "--help") and is-empty(rest) then: block:
        print(usage + "\n")
        native.quit(0)
      end
      | (command == "plan") or (command == "plan-batch") or (command == "plan-batch-pruned") then:
        cases (List) rest:
          | link(path, extra) => if is-empty(extra): run-file(command, path) else: fail(usage) end
          | empty => fail(usage)
        end
      | otherwise: fail(usage)
    end
  | empty => fail(usage)
end
