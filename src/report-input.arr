provide: load-report end

import either as E
import json-structs as J
import lilt-native as native
import file("batch.arr") as batch
import file("input.arr") as input

type Result<a> = E.Either<String, a>

fun sorted(ids :: List<String>) -> List<String>:
  ids.sort-by(lam(a :: String, b :: String): a < b end,
    lam(a :: String, b :: String): a == b end)
end

fun placement(value :: J.JSON, path :: String, jobs :: List<batch.ResourceRequest>)
    -> Result<batch.Placement>:
  input.bind(input.object(value, path), lam(obj):
    input.bind(input.field(obj, "request_id", path, input.word), lam(id):
      input.bind(input.field(obj, "room_id", path, input.word), lam(room):
        input.bind(input.field(obj, "start_minute", path, input.whole), lam(start):
          input.bind(input.field(obj, "stop_minute", path, input.whole), lam(stop):
            input.bind(input.field(obj, "resources", path, input.words), lam(claims):
              if sorted(claims) == sorted(batch.claims-for(id, jobs)):
                E.right(batch.scheduled(id, room, start, stop))
              else: E.left(path + ".resources: resource claims do not match schedule")
              end
            end)
          end)
        end)
      end)
    end)
  end)
end

# Each input minute is bounded, but the aggregate may exceed a single minute field.
fun total(value :: J.JSON, path :: String) -> Result<Number>:
  cases (J.JSON) value:
    | j-num(n) =>
      if num-is-integer(n) and (n >= 0) and (n <= 9007199254740991): E.right(n)
      else: E.left(path + " must be a nonnegative safe integer")
      end
    | else => E.left(path + " must be a nonnegative safe integer")
  end
end

fun plan(value :: J.JSON, path :: String, status :: String, jobs :: List<batch.ResourceRequest>)
    -> Result<batch.Plan>:
  input.bind(input.object(value, path), lam(obj):
    input.bind(input.field(obj, "placements", path, lam(raw, at):
      input.decode-array(raw, at, lam(item, entry): placement(item, entry, jobs) end)
    end), lam(placed):
      input.bind(input.field(obj, "unplaced", path, input.words), lam(unplaced):
        input.bind(input.field(obj, "total_shift_minutes", path, total), lam(shift):
          if (status == "complete") <> is-empty(unplaced):
            E.left("$.status does not match the unplaced list")
          else: E.right(batch.solved(placed, unplaced, shift))
          end
        end)
      end)
    end)
  end)
end

# Check only plan feasibility. Explanations and solver counters are not proof.
fun decode(value :: J.JSON, jobs :: List<batch.ResourceRequest>) -> Result<batch.Plan>:
  input.bind(input.object(value, "$"), lam(obj):
    input.bind(input.field(obj, "version", "$", input.whole), lam(version):
      if (version == 2) or (version == 3):
        input.bind(input.field(obj, "status", "$", input.word), lam(status):
          if (status == "complete") or (status == "partial"):
            input.field(obj, "plan", "$", lam(raw, at): plan(raw, at, status, jobs) end)
          else: E.left("$.status must be complete or partial")
          end
        end)
      else: E.left("unsupported equipment report version: " + num-to-string(version))
      end
    end)
  end)
end

fun load-report(path :: String, jobs :: List<batch.ResourceRequest>) -> Result<batch.Plan>:
  cases (E.Either) native.attempt(lam(): native.read-text(path) end):
    | left(text) => input.bind(input.read-json(text), lam(value): decode(value, jobs) end)
    | right(_error) => E.left("unable to read report: " + path)
  end
end
