import cmdline-lib as cli
import either as E
import lilt-native as native
import file("../src/input.arr") as input
import file("../src/rooms.arr") as rooms
import file("../src/report.arr") as report

usage = "Usage: lilt plan SCHEDULE.json"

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
  is-regular = cases (E.Either) native.attempt(lam(): native.regular-file(path) end):
    | left(value) => value
    | right(error) => false
  end
  if not(is-regular): fail("not a readable regular file: " + path)
  else:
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
      | command == "plan" then:
        cases (List) rest:
          | link(path, extra) => if is-empty(extra): run-plan(path) else: fail(usage) end
          | empty => fail(usage)
        end
      | otherwise: fail(usage)
    end
  | empty => fail(usage)
end
