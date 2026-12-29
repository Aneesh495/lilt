import cmdline-lib as cli
import either as E
import lilt-native as native
import file("../src/input.arr") as input
import file("../src/rooms.arr") as rooms
import file("../src/batch.arr") as batch
import file("../src/capacity.arr") as capacity
import file("../src/priority.arr") as policy
import file("../src/robust.arr") as robust
import file("../src/capacity-verify.arr") as capacity-verify
import file("../src/batch-json.arr") as batch-json
import file("../src/report.arr") as report
import file("../src/report-input.arr") as report-input
import file("../src/verify.arr") as verify
import file("../src/incident.arr") as incident
import file("../src/incident-input.arr") as incident-input
import file("../src/snapshot.arr") as snapshot

usage = "Usage: lilt plan SCHEDULE.json\n       lilt plan-batch BATCH.json\n       lilt plan-batch-pruned BATCH.json\n       lilt plan-batch-pruned --json BATCH.json\n       lilt plan-batch-equipment --json BATCH.json\n       lilt plan-batch-equipment --explain-json BATCH.json\n       lilt verify-batch-equipment BATCH.json REPORT.json\n       lilt plan-batch-capacity --json BATCH.json\n       lilt verify-batch-capacity BATCH.json REPORT.json\n       lilt plan-batch-policy --json BATCH.json\n       lilt verify-batch-policy BATCH.json REPORT.json\n       lilt plan-batch-robust --json BATCH.json\n       lilt verify-batch-robust BATCH.json REPORT.json\n       lilt plan-batch-recourse --json BATCH.json\n       lilt verify-batch-recourse BATCH.json REPORT.json\n       lilt plan-batch-joint-recourse --json BATCH.json\n       lilt verify-batch-joint-recourse BATCH.json REPORT.json\n       lilt repair-room-closure TIMETABLE.json\n       lilt verify-room-closure TIMETABLE.json REPORT.json\n       lilt repair-room-closures TIMETABLE.json\n       lilt verify-room-closures TIMETABLE.json REPORT.json\n       lilt apply-room-closures TIMETABLE.json REPORT.json [--output FILE]\n       lilt prepare-next-incident NEXT.json SNAPSHOT.json\n       lilt repair-room-closures-with-retries NEXT.json SNAPSHOT.json\n       lilt verify-room-closures-with-retries NEXT.json SNAPSHOT.json REPORT.json\n       lilt apply-room-closures-with-retries NEXT.json SNAPSHOT.json REPORT.json [--output FILE]"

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

fun regular-path(path :: String) -> Boolean:
  cases (E.Either) native.attempt(lam(): native.regular-file(path) end):
    | left(value) => value
    | right(error) => false
  end
end

fun regular-path-error(path :: String) -> String:
  "not a readable regular file: " + path
end

fun show-json(result :: batch-json.JsonReport) block:
  if (result.code == 2) or (result.code == 4):
    print-error(result.text + "\n")
  else:
    print(result.text + "\n")
  end
  native.quit(result.code)
end

fun run-json-batch(path :: String) block:
  if not(regular-path(path)):
    show-json(batch-json.rejected(regular-path-error(path)))
  else:
    cases (E.Either) input.load-pruned-batch(path):
      | left(problem) => show-json(batch-json.rejected(problem))
      | right(plan) =>
        show-json(batch-json.encode(batch.plan-pruned-report(plan.requests, plan.catalogue,
          plan.search-limit)))
    end
  end
end

fun equipment-error(problem :: String, explain :: Boolean) block:
  if explain: show-json(batch-json.reject-explanation(problem))
  else: show-json(batch-json.reject-equipment(problem))
  end
end

fun run-equipment-batch(path :: String, explain :: Boolean) block:
  if not(regular-path(path)):
    equipment-error(regular-path-error(path), explain)
  else:
    cases (E.Either) input.load-equipment-batch(path):
      | left(problem) => equipment-error(problem, explain)
      | right(plan) =>
        if explain:
          show-json(batch-json.encode-explanation(batch.explain-resource-plan(plan.requests,
            plan.catalogue, plan.bookings, plan.state-limit), plan.requests))
        else:
          show-json(batch-json.encode-equipment(batch.plan-resources-with-bookings(plan.requests,
            plan.catalogue, plan.bookings, plan.state-limit), plan.requests))
        end
    end
  end
end

fun run-capacity-batch(path :: String) block:
  if not(regular-path(path)):
    show-json(batch-json.reject-capacity(regular-path-error(path)))
  else:
    cases (E.Either) input.load-capacity-batch(path):
      | left(problem) => show-json(batch-json.reject-capacity(problem))
      | right(schedule) =>
        result = capacity.plan-capacity-report(schedule.requests, schedule.catalogue,
          schedule.equipment-bookings, schedule.pools, schedule.pool-bookings, schedule.state-limit)
        cases (batch.SearchReport) result:
          | certified(plan, _) =>
            cases (verify.Verification) capacity-verify.check-capacity(plan, schedule.requests,
                schedule.catalogue, schedule.equipment-bookings, schedule.pools, schedule.pool-bookings):
              | failed(reason) => show-json(batch-json.reject-capacity("capacity verification failed: " + reason))
              | feasible(_, _) => show-json(batch-json.encode-capacity(result, schedule.requests))
            end
          | else => show-json(batch-json.encode-capacity(result, schedule.requests))
        end
    end
  end
end

fun run-capacity-verification(schedule-path :: String, report-path :: String) block:
  if not(regular-path(schedule-path)): fail(regular-path-error(schedule-path))
  else if not(regular-path(report-path)): fail(regular-path-error(report-path))
  else:
    cases (E.Either) input.load-capacity-batch(schedule-path):
      | left(problem) => fail(problem)
      | right(schedule) =>
        cases (E.Either) report-input.load-capacity-report(report-path, schedule.requests):
          | left(problem) => fail(problem)
          | right(plan) =>
            cases (verify.Verification) capacity-verify.check-capacity(plan, schedule.requests,
                schedule.catalogue, schedule.equipment-bookings, schedule.pools, schedule.pool-bookings):
              | failed(reason) => fail(reason)
              | feasible(count, shift) => block:
                print("Feasible: " + num-to-string(count) + " placed, total shift " +
                  num-to-string(shift) + " minutes, capacity verified\n")
                native.quit(0)
              end
            end
        end
    end
  end
end


fun run-policy-batch(path :: String) block:
  if not(regular-path(path)):
    show-json(batch-json.reject-policy(regular-path-error(path)))
  else:
    cases (E.Either) input.load-policy-batch(path):
      | left(problem) => show-json(batch-json.reject-policy(problem))
      | right(schedule) =>
        result = policy.plan-policy(schedule.requests, schedule.catalogue,
          schedule.equipment-bookings, schedule.pools, schedule.pool-bookings, schedule.state-limit)
        cases (policy.PolicyReport) result:
          | policy-certified(plan, objective, _) =>
            cases (verify.Verification) policy.check-policy(plan, objective, schedule.requests,
                schedule.catalogue, schedule.equipment-bookings, schedule.pools, schedule.pool-bookings):
              | failed(reason) => show-json(batch-json.reject-policy("policy verification failed: " + reason))
              | feasible(_, _) => show-json(batch-json.encode-policy(result, schedule.requests))
            end
          | else => show-json(batch-json.encode-policy(result, schedule.requests))
        end
    end
  end
end

fun run-policy-verification(schedule-path :: String, report-path :: String) block:
  if not(regular-path(schedule-path)): fail(regular-path-error(schedule-path))
  else if not(regular-path(report-path)): fail(regular-path-error(report-path))
  else:
    cases (E.Either) input.load-policy-batch(schedule-path):
      | left(problem) => fail(problem)
      | right(schedule) =>
        cases (E.Either) report-input.load-policy-report(report-path, schedule.requests):
          | left(problem) => fail(problem)
          | right(evidence) =>
            cases (verify.Verification) policy.check-policy(evidence.plan, evidence.objective, schedule.requests,
                schedule.catalogue, schedule.equipment-bookings, schedule.pools, schedule.pool-bookings):
              | failed(reason) => fail(reason)
              | feasible(count, shift) => block:
                print("Feasible: " + num-to-string(count) + " placed, total shift " +
                  num-to-string(shift) + " minutes, policy score verified (not an optimality proof)\n")
                native.quit(0)
              end
            end
        end
    end
  end
end



fun run-recourse-batch(path :: String) block:
  if not(regular-path(path)): show-json(batch-json.reject-recourse(regular-path-error(path)))
  else:
    cases (E.Either) input.load-recourse-batch(path):
      | left(problem) => show-json(batch-json.reject-recourse(problem))
      | right(schedule) =>
        base = schedule.base
        result = robust.plan-recourse(base.requests, base.catalogue, base.equipment-bookings,
          base.pools, base.pool-bookings, schedule.scenarios, base.state-limit)
        cases (robust.RecourseReport) result:
          | recourse-certified(_, _, _, _, _, _, _) =>
            if robust.check-recourse(result, base.requests, base.catalogue, base.equipment-bookings,
                base.pools, base.pool-bookings, schedule.scenarios, base.state-limit):
              show-json(batch-json.encode-recourse(result, base.requests, schedule.source-sha256))
            else: show-json(batch-json.reject-recourse("recourse verification failed"))
            end
          | else => show-json(batch-json.encode-recourse(result, base.requests, schedule.source-sha256))
        end
    end
  end
end

fun run-recourse-verification(schedule-path :: String, report-path :: String) block:
  if not(regular-path(schedule-path)): fail(regular-path-error(schedule-path))
  else if not(regular-path(report-path)): fail(regular-path-error(report-path))
  else:
    cases (E.Either) input.load-recourse-batch(schedule-path):
      | left(problem) => fail(problem)
      | right(schedule) =>
        base = schedule.base
        ids = schedule.scenarios.map(lam(item :: robust.Scenario): item.id end)
        cases (E.Either) report-input.load-recourse-report(report-path, base.requests, ids,
            schedule.source-sha256, base.state-limit):
          | left(problem) => fail(problem)
          | right(evidence) =>
            if robust.check-recourse(evidence, base.requests, base.catalogue, base.equipment-bookings,
                base.pools, base.pool-bookings, schedule.scenarios, base.state-limit): block:
              print("Recourse verified in " + num-to-string(ids.length()) + " scenarios (not an optimality proof)\n")
              native.quit(0)
            end
            else: fail("recourse verification failed")
            end
        end
    end
  end
end


fun joint-result(schedule :: input.RobustBatchPlan) -> batch-json.JsonReport:
  base = schedule.base
  result = robust.plan-joint-recourse(base.requests, base.catalogue, base.equipment-bookings,
    base.pools, base.pool-bookings, schedule.scenarios, base.state-limit)
  cases (robust.JointReport) result:
    | joint-certified(_, _, _, _, _) =>
      if robust.check-joint(result, base.requests, base.catalogue, base.equipment-bookings,
          base.pools, base.pool-bookings, schedule.scenarios, base.state-limit):
        batch-json.encode-joint(result, base.requests, schedule.source-sha256)
      else: batch-json.reject-joint("joint independent feasibility verification failed")
      end
    | else => batch-json.encode-joint(result, base.requests, schedule.source-sha256)
  end
end

fun run-joint-batch(path :: String) block:
  if not(regular-path(path)): show-json(batch-json.reject-joint(regular-path-error(path)))
  else:
    cases (E.Either) input.load-joint-batch(path):
      | left(problem) => show-json(batch-json.reject-joint(problem))
      | right(schedule) => show-json(joint-result(schedule))
    end
  end
end

# A version-10 receipt is intentionally canonical. Re-execute the verified
# complete bounded search, including every common candidate, then compare
# canonical bytes, not a user-supplied outer hash. This establishes
# reproducibility and verifies feasibility/score, not generic optimality.
fun run-joint-verification(schedule-path :: String, report-path :: String) block:
  if not(regular-path(schedule-path)): fail(regular-path-error(schedule-path))
  else if not(regular-path(report-path)): fail(regular-path-error(report-path))
  else:
    cases (E.Either) input.load-joint-batch(schedule-path):
      | left(problem) => fail(problem)
      | right(schedule) =>
        cases (E.Either) input.read-schedule(report-path):
          | left(problem) => fail(problem)
          | right(saved) =>
            expected = joint-result(schedule)
            if (expected.code == 0) and ((saved == expected.text) or (saved == (expected.text + "\n"))): block:
              print("Joint recourse: independent feasibility and score verified; exact canonical campaign replay matched (not an independent optimality proof)\n")
              native.quit(0)
            end
            else: fail("joint recourse canonical receipt mismatch or no certified campaign")
            end
        end
    end
  end
end

fun run-robust-batch(path :: String) block:
  if not(regular-path(path)): show-json(batch-json.reject-robust(regular-path-error(path)))
  else:
    cases (E.Either) input.load-robust-batch(path):
      | left(problem) => show-json(batch-json.reject-robust(problem))
      | right(schedule) =>
        base = schedule.base
        result = robust.plan-robust(base.requests, base.catalogue, base.equipment-bookings,
          base.pools, base.pool-bookings, schedule.scenarios, base.state-limit)
        cases (policy.PolicyReport) result.result:
          | policy-certified(plan, objective, _) =>
            cases (verify.Verification) robust.check-robust(plan, objective, base.requests,
                base.catalogue, base.equipment-bookings, base.pools, base.pool-bookings, schedule.scenarios):
              | failed(reason) => show-json(batch-json.reject-robust("robust verification failed: " + reason))
              | feasible(_, _) => show-json(batch-json.encode-robust(result, base.requests, schedule.source-sha256))
            end
          | else => show-json(batch-json.encode-robust(result, base.requests, schedule.source-sha256))
        end
    end
  end
end

fun run-robust-verification(schedule-path :: String, report-path :: String) block:
  if not(regular-path(schedule-path)): fail(regular-path-error(schedule-path))
  else if not(regular-path(report-path)): fail(regular-path-error(report-path))
  else:
    cases (E.Either) input.load-robust-batch(schedule-path):
      | left(problem) => fail(problem)
      | right(schedule) =>
        base = schedule.base
        ids = schedule.scenarios.map(lam(item :: robust.Scenario): item.id end)
        cases (E.Either) report-input.load-robust-report(report-path, base.requests, ids,
            schedule.source-sha256, base.state-limit):
          | left(problem) => fail(problem)
          | right(evidence) =>
            cases (verify.Verification) robust.check-robust(evidence.plan, evidence.objective,
                base.requests, base.catalogue, base.equipment-bookings, base.pools,
                base.pool-bookings, schedule.scenarios):
              | failed(reason) => fail(reason)
              | feasible(count, shift) => block:
                print("Feasible: " + num-to-string(count) + " placed, total shift " +
                  num-to-string(shift) + " minutes, robust score verified in " +
                  num-to-string(ids.length()) + " scenarios (not an optimality proof)\n")
                native.quit(0)
              end
            end
        end
    end
  end
end

fun show-closure(result :: batch.ExplainedPlan, jobs :: List<batch.ResourceRequest>,
    retained :: List<incident.Booking>, venues :: List<rooms.Room>,
    bookings :: List<batch.ResourceBooking>) block:
  cases (batch.SearchReport) result.report:
    | certified(plan, _) =>
      cases (verify.Verification) verify.check-feasible(plan, jobs, venues, bookings):
        | feasible(_, _) => show-json(batch-json.encode-closure(result, jobs, retained))
        | failed(reason) => show-json(batch-json.reject-closure("repair failed verification: " + reason))
      end
    | else => show-json(batch-json.encode-closure(result, jobs, retained))
  end
end

fun load-closure-schedule(path :: String, multiple :: Boolean)
    -> E.Either<String, incident-input.ClosurePlan>:
  if multiple: incident-input.load-closures(path)
  else: incident-input.load-closure(path)
  end
end

fun run-closure(path :: String, multiple :: Boolean) block:
  if not(regular-path(path)):
    show-json(batch-json.reject-closure(regular-path-error(path)))
  else:
    cases (E.Either) load-closure-schedule(path, multiple):
      | left(problem) => show-json(batch-json.reject-closure(problem))
      | right(plan) =>
        cases (incident.Preparation) incident.prepare-room-closures(plan.timetable, plan.catalogue,
            plan.bookings, plan.outages):
          | rejected(reason) => show-json(batch-json.reject-closure(reason))
          | ready(jobs, retained, venues, bookings) =>
            show-closure(batch.explain-resource-plan(jobs, venues, bookings, plan.state-limit),
              jobs, retained, venues, bookings)
        end
    end
  end
end

fun run-closure-args(rest :: List<String>, multiple :: Boolean) block:
  cases (List) rest:
    | link(path, tail) =>
      if is-empty(tail): run-closure(path, multiple)
      else: show-json(batch-json.reject-closure(usage))
      end
    | empty => show-json(batch-json.reject-closure(usage))
  end
end

fun run-verification(schedule-path :: String, report-path :: String) block:
  if not(regular-path(schedule-path)): fail(regular-path-error(schedule-path))
  else if not(regular-path(report-path)): fail(regular-path-error(report-path))
  else:
    cases (E.Either) input.load-equipment-batch(schedule-path):
      | left(problem) => fail(problem)
      | right(schedule) =>
        cases (E.Either) report-input.load-report(report-path, schedule.requests):
          | left(problem) => fail(problem)
          | right(plan) =>
            cases (verify.Verification) verify.check-feasible(plan, schedule.requests,
                schedule.catalogue, schedule.bookings):
              | failed(reason) => fail(reason)
              | feasible(count, shift) => block:
                print("Feasible: " + num-to-string(count) + " placed, total shift " +
                  num-to-string(shift) + " minutes\n")
                native.quit(0)
              end
            end
        end
    end
  end
end

fun verify-closure(schedule-path :: String, report-path :: String, multiple :: Boolean) block:
  if not(regular-path(schedule-path)): fail(regular-path-error(schedule-path))
  else if not(regular-path(report-path)): fail(regular-path-error(report-path))
  else:
    cases (E.Either) load-closure-schedule(schedule-path, multiple):
      | left(problem) => fail(problem)
      | right(schedule) =>
        cases (incident.Preparation) incident.prepare-room-closures(schedule.timetable,
            schedule.catalogue, schedule.bookings, schedule.outages):
          | rejected(reason) => fail(reason)
          | ready(jobs, retained, venues, bookings) =>
            cases (E.Either) report-input.load-closure-report(report-path, jobs, retained):
              | left(problem) => fail(problem)
              | right(plan) =>
                cases (verify.Verification) verify.check-feasible(plan, jobs, venues, bookings):
                  | failed(reason) => fail(reason)
                  | feasible(count, shift) => block:
                    print("Feasible: " + num-to-string(count) + " rescheduled, " +
                      num-to-string(retained.length()) + " retained, total shift " +
                      num-to-string(shift) + " minutes\n")
                    native.quit(0)
                  end
                end
            end
        end
    end
  end
end

fun snapshot-error(reason :: String) block:
  show-json(batch-json.reject-snapshot(reason))
end

fun save-snapshot(result :: batch-json.JsonReport, output :: Option<String>) block:
  if result.code == 2: show-json(result)
  else:
    cases (Option) output:
      | none => show-json(result)
      | some(path) => block:
        problem = native.write-new-file(path, result.text + "\n")
        if problem == "": native.quit(result.code)
        else: snapshot-error(problem)
        end
      end
    end
  end
end

fun apply-closures(schedule-path :: String, report-path :: String, output :: Option<String>) block:
  if not(regular-path(schedule-path)): snapshot-error(regular-path-error(schedule-path))
  else if not(regular-path(report-path)): snapshot-error(regular-path-error(report-path))
  else:
    cases (E.Either) incident-input.load-closures(schedule-path):
      | left(problem) => snapshot-error(problem)
      | right(schedule) =>
        cases (incident.Preparation) incident.prepare-room-closures(schedule.timetable,
            schedule.catalogue, schedule.bookings, schedule.outages):
          | rejected(reason) => snapshot-error(reason)
          | ready(jobs, retained, _venues, _bookings) =>
            cases (E.Either) report-input.load-closure-report(report-path, jobs, retained):
              | left(problem) => snapshot-error(problem)
              | right(plan) =>
                result = batch-json.encode-snapshot(snapshot.apply-repair(schedule.timetable,
                  schedule.catalogue, schedule.bookings, schedule.outages, plan))
                save-snapshot(result, output)
            end
        end
    end
  end
end

fun prepare-next-incident(incident-path :: String, snapshot-path :: String) block:
  if not(regular-path(incident-path)): fail(regular-path-error(incident-path))
  else if not(regular-path(snapshot-path)): fail(regular-path-error(snapshot-path))
  else:
    cases (E.Either) incident-input.load-next-incident(incident-path, snapshot-path):
      | left(problem) => fail(problem)
      | right(plan) =>
        cases (incident.Preparation) incident.prepare-room-closures(plan.timetable,
            plan.catalogue, plan.bookings, plan.outages):
          | rejected(reason) => fail(reason)
          | ready(_, _, _, _) => show-json(batch-json.encode-next-incident(plan))
        end
    end
  end
end

fun show-retry-closure(result :: batch.ExplainedPlan, jobs :: List<batch.ResourceRequest>,
    retained :: List<incident.Booking>, venues :: List<rooms.Room>,
    bookings :: List<batch.ResourceBooking>, ids :: List<String>,
    deferred :: List<incident.Booking>) block:
  cases (batch.SearchReport) result.report:
    | certified(plan, _) =>
      cases (verify.Verification) verify.check-feasible(plan, jobs, venues, bookings):
        | feasible(_, _) => show-json(batch-json.encode-retry-closure(result, jobs, retained, ids, deferred))
        | failed(reason) => show-json(batch-json.reject-retry-closure("retry failed verification: " + reason))
      end
    | else => show-json(batch-json.encode-retry-closure(result, jobs, retained, ids, deferred))
  end
end

fun repair-with-retries(incident-path :: String, snapshot-path :: String) block:
  if not(regular-path(incident-path)):
    show-json(batch-json.reject-retry-closure(regular-path-error(incident-path)))
  else if not(regular-path(snapshot-path)):
    show-json(batch-json.reject-retry-closure(regular-path-error(snapshot-path)))
  else:
    cases (E.Either) incident-input.load-retry-incident(incident-path, snapshot-path):
      | left(problem) => show-json(batch-json.reject-retry-closure(problem))
      | right(request) =>
        calendar = request.calendar
        cases (snapshot.RetryPreparation) snapshot.prepare-retries(request.previous, request.retry-ids,
            calendar.catalogue, calendar.bookings, calendar.outages):
          | retry-rejected(reason) => show-json(batch-json.reject-retry-closure(reason))
          | retry-ready(jobs, retained, venues, bookings, _, deferred) =>
            show-retry-closure(batch.explain-resource-plan(jobs, venues, bookings, calendar.state-limit),
              jobs, retained, venues, bookings, request.retry-ids, deferred)
        end
    end
  end
end

fun retry-report-error(reason :: String, applying :: Boolean) block:
  if applying: snapshot-error(reason)
  else: fail(reason)
  end
end

data RetryReportMode:
  | verify-retry
  | apply-retry(output :: Option<String>)
end

fun finish-retry-report(plan :: batch.Plan, request :: incident-input.RetryIncident,
    jobs :: List<batch.ResourceRequest>, kept :: List<incident.Booking>,
    venues :: List<rooms.Room>, bookings :: List<batch.ResourceBooking>,
    mode :: RetryReportMode) block:
  cases (RetryReportMode) mode:
    | apply-retry(output) =>
      calendar = request.calendar
      result = batch-json.encode-snapshot(snapshot.apply-retries(request.previous, request.retry-ids,
        calendar.catalogue, calendar.bookings, calendar.outages, plan))
      save-snapshot(result, output)
    | verify-retry =>
      cases (verify.Verification) verify.check-feasible(plan, jobs, venues, bookings):
        | failed(reason) => fail(reason)
        | feasible(count, shift) => block:
          print("Feasible: " + num-to-string(count) + " rescheduled, " +
            num-to-string(kept.length()) + " retained, total shift " + num-to-string(shift) + " minutes\n")
          native.quit(0)
        end
      end
  end
end

fun consume-retry-report(incident-path :: String, snapshot-path :: String,
    report-path :: String, mode :: RetryReportMode) block:
  applying = is-apply-retry(mode)
  if not(regular-path(incident-path)): retry-report-error(regular-path-error(incident-path), applying)
  else if not(regular-path(snapshot-path)): retry-report-error(regular-path-error(snapshot-path), applying)
  else if not(regular-path(report-path)): retry-report-error(regular-path-error(report-path), applying)
  else:
    cases (E.Either) incident-input.load-retry-incident(incident-path, snapshot-path):
      | left(problem) => retry-report-error(problem, applying)
      | right(request) =>
        calendar = request.calendar
        cases (snapshot.RetryPreparation) snapshot.prepare-retries(request.previous, request.retry-ids,
            calendar.catalogue, calendar.bookings, calendar.outages):
          | retry-rejected(reason) => retry-report-error(reason, applying)
          | retry-ready(jobs, retained, venues, bookings, _, deferred) =>
            cases (E.Either) report-input.load-retry-report(report-path, jobs, retained,
                request.retry-ids, deferred):
              | left(problem) => retry-report-error(problem, applying)
              | right(plan) => finish-retry-report(plan, request, jobs, retained, venues, bookings, mode)
            end
        end
    end
  end
end

fun run-retry-report-args(rest :: List<String>, applying :: Boolean) block:
  cases (List) rest:
    | link(incident-path, after-incident) =>
      cases (List) after-incident:
        | link(snapshot-path, after-snapshot) =>
          cases (List) after-snapshot:
            | link(report-path, extra) =>
              cases (List) extra:
                | empty =>
                  mode = if applying: apply-retry(none) else: verify-retry end
                  consume-retry-report(incident-path, snapshot-path, report-path, mode)
                | link(flag, values) =>
                  cases (List) values:
                    | link(output, tail) =>
                      if applying and (flag == "--output") and is-empty(tail):
                        consume-retry-report(incident-path, snapshot-path, report-path, apply-retry(some(output)))
                      else: retry-report-error(usage, applying)
                      end
                    | empty => retry-report-error(usage, applying)
                  end
              end
            | empty => retry-report-error(usage, applying)
          end
        | empty => retry-report-error(usage, applying)
      end
    | empty => retry-report-error(usage, applying)
  end
end

fun invalid-report-arguments(command :: String) block:
  if command == "apply-room-closures": snapshot-error(usage)
  else if command == "repair-room-closures-with-retries": show-json(batch-json.reject-retry-closure(usage))
  else: fail(usage)
  end
end

fun run-verification-args(command :: String, rest :: List<String>) block:
  cases (List) rest:
    | link(schedule, tail) =>
      cases (List) tail:
        | link(report-path, extra) =>
          if command == "apply-room-closures":
            cases (List) extra:
              | empty => apply-closures(schedule, report-path, none)
              | link(flag, operands) =>
                cases (List) operands:
                  | link(output, remainder) =>
                    if (flag == "--output") and is-empty(remainder):
                      apply-closures(schedule, report-path, some(output))
                    else: invalid-report-arguments(command)
                    end
                  | empty => invalid-report-arguments(command)
                end
            end
          else if not(is-empty(extra)): invalid-report-arguments(command)
          else if command == "prepare-next-incident": prepare-next-incident(schedule, report-path)
          else if command == "repair-room-closures-with-retries": repair-with-retries(schedule, report-path)
          else if command == "verify-room-closure": verify-closure(schedule, report-path, false)
          else if command == "verify-room-closures": verify-closure(schedule, report-path, true)
          else if command == "verify-batch-capacity": run-capacity-verification(schedule, report-path)
          else if command == "verify-batch-policy": run-policy-verification(schedule, report-path)
          else if command == "verify-batch-robust": run-robust-verification(schedule, report-path)
          else if command == "verify-batch-recourse": run-recourse-verification(schedule, report-path)
          else if command == "verify-batch-joint-recourse": run-joint-verification(schedule, report-path)
          else: run-verification(schedule, report-path)
          end
        | empty => invalid-report-arguments(command)
      end
    | empty => invalid-report-arguments(command)
  end
end

fun run-file(command :: String, path :: String) block:
  if not(regular-path(path)): fail(regular-path-error(path))
  else if command == "plan": run-plan(path)
  else if command == "plan-batch": run-batch(path)
  else: run-pruned-batch(path)
  end
end

fun run-arguments(command :: String, rest :: List<String>) block:
  cases (List) rest:
    | empty => fail(usage)
    | link(first, extra) =>
      explain = (command == "plan-batch-equipment") and (first == "--explain-json")
      if explain or (((command == "plan-batch-pruned") or (command == "plan-batch-equipment") or (command == "plan-batch-capacity") or (command == "plan-batch-policy") or (command == "plan-batch-robust") or (command == "plan-batch-recourse") or (command == "plan-batch-joint-recourse")) and (first == "--json")):
        cases (List) extra:
          | link(path, tail) =>
            if not(is-empty(tail)): fail(usage)
            else if command == "plan-batch-equipment": run-equipment-batch(path, explain)
            else if command == "plan-batch-capacity": run-capacity-batch(path)
            else if command == "plan-batch-policy": run-policy-batch(path)
            else if command == "plan-batch-robust": run-robust-batch(path)
            else if command == "plan-batch-recourse": run-recourse-batch(path)
            else if command == "plan-batch-joint-recourse": run-joint-batch(path)
            else: run-json-batch(path)
            end
          | empty => fail(usage)
        end
      else if is-empty(extra) and (command <> "plan-batch-equipment") and (command <> "plan-batch-capacity") and (command <> "plan-batch-policy") and (command <> "plan-batch-robust") and (command <> "plan-batch-recourse") and (command <> "plan-batch-joint-recourse"): run-file(command, first)
      else: fail(usage)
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
      | command == "repair-room-closure" then: run-closure-args(rest, false)
      | command == "repair-room-closures" then: run-closure-args(rest, true)
      | command == "verify-room-closures-with-retries" then: run-retry-report-args(rest, false)
      | command == "apply-room-closures-with-retries" then: run-retry-report-args(rest, true)
      | (command == "verify-batch-equipment") or (command == "verify-batch-capacity") or (command == "verify-batch-policy") or (command == "verify-batch-robust") or (command == "verify-batch-recourse") or (command == "verify-batch-joint-recourse") or (command == "verify-room-closure") or
          (command == "verify-room-closures") or (command == "apply-room-closures") or
          (command == "prepare-next-incident") or (command == "repair-room-closures-with-retries") then:
        run-verification-args(command, rest)
      | (command == "plan") or (command == "plan-batch") or (command == "plan-batch-pruned") or
          (command == "plan-batch-equipment") or (command == "plan-batch-capacity") or (command == "plan-batch-policy") or (command == "plan-batch-robust") or (command == "plan-batch-recourse") or (command == "plan-batch-joint-recourse") then:
        run-arguments(command, rest)
      | otherwise: fail(usage)
    end
  | empty => fail(usage)
end
