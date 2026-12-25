provide: load-report, load-closure-report, load-retry-report, load-capacity-report, load-policy-report, load-robust-report, load-recourse-report end
provide-types *

import either as E
import json-structs as J
import string-dict as SD
import lilt-native as native
import file("batch.arr") as batch
import file("capacity.arr") as capacity
import file("priority.arr") as policy
import file("robust.arr") as robust
import file("incident.arr") as incident
import file("input.arr") as input

type Result<a> = E.Either<String, a>

fun sorted(ids :: List<String>) -> List<String>:
  ids.sort-by(lam(a :: String, b :: String): a < b end,
    lam(a :: String, b :: String): a == b end)
end

data Claim:
  | claim(item :: batch.Placement, resources :: List<String>)
end

fun read-claim(value :: J.JSON, path :: String) -> Result<Claim>:
  input.bind(input.object(value, path), lam(obj):
    input.bind(input.field(obj, "request_id", path, input.word), lam(id):
      input.bind(input.field(obj, "room_id", path, input.word), lam(room):
        input.bind(input.field(obj, "start_minute", path, input.whole), lam(start):
          input.bind(input.field(obj, "stop_minute", path, input.whole), lam(stop):
            input.bind(input.field(obj, "resources", path, input.words), lam(claims):
              E.right(claim(batch.scheduled(id, room, start, stop), sorted(claims)))
            end)
          end)
        end)
      end)
    end)
  end)
end

fun placement(value :: J.JSON, path :: String, jobs :: List<batch.ResourceRequest>)
    -> Result<batch.Placement>:
  input.bind(read-claim(value, path), lam(entry :: Claim):
    item :: batch.Placement = entry.item
    if entry.resources == sorted(batch.claims-for(item.request-id, jobs)):
      E.right(item)
    else: E.left(path + ".resources: resource claims do not match schedule")
    end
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

fun read-report(path :: String) -> Result<J.JSON>:
  cases (E.Either) native.attempt(lam(): native.read-text(path) end):
    | left(text) => input.read-json(text)
    | right(_error) => E.left("unable to read report: " + path)
  end
end

fun load-report(path :: String, jobs :: List<batch.ResourceRequest>) -> Result<batch.Plan>:
  input.bind(read-report(path), lam(value): decode(value, jobs) end)
end

fun claim-id(entry :: Claim) -> String:
  item :: batch.Placement = entry.item
  item.request-id
end

fun order-claims(answers :: List<Claim>) -> List<Claim>:
  answers.sort-by(lam(a :: Claim, b :: Claim): claim-id(a) < claim-id(b) end,
    lam(a :: Claim, b :: Claim): claim-id(a) == claim-id(b) end)
end

fun retained-claim(entry :: incident.Booking) -> Claim:
  claim(batch.scheduled(entry.id, entry.room-id, entry.slot.start, entry.slot.stop),
    sorted(entry.resources))
end

# Match the reported partition against the validated original, not against the solver's output.
fun closure-plan(obj :: J.JSON, jobs :: List<batch.ResourceRequest>,
    kept :: List<incident.Booking>) -> Result<batch.Plan>:
  input.bind(input.object(obj, "$"), lam(fields):
    input.bind(input.field(fields, "version", "$", input.whole), lam(version):
      if version <> 4: E.left("unsupported room closure report version: " + num-to-string(version))
      else:
        input.bind(input.field(fields, "status", "$", input.word), lam(status):
          if (status <> "complete") and (status <> "partial"):
            E.left("$.status must be complete or partial")
          else:
            input.bind(input.field(fields, "displaced", "$", input.words), lam(displaced):
              ids = jobs.map(lam(job :: batch.ResourceRequest): job.base.id end)
              if sorted(displaced) <> sorted(ids):
                E.left("$.displaced: displaced IDs do not match the original closure")
              else:
                input.bind(input.field(fields, "retained", "$", lam(raw, at):
                  input.decode-array(raw, at, read-claim)
                end), lam(reported :: List<Claim>):
                  if order-claims(reported) <> order-claims(kept.map(retained-claim)):
                    E.left("$.retained: retained allocations do not match the original timetable")
                  else: input.field(fields, "plan", "$", lam(raw, at): plan(raw, at, status, jobs) end)
                  end
                end)
              end
            end)
          end
        end)
      end
    end)
  end)
end

fun load-closure-report(path :: String, jobs :: List<batch.ResourceRequest>,
    kept :: List<incident.Booking>) -> Result<batch.Plan>:
  input.bind(read-report(path), lam(value): closure-plan(value, jobs, kept) end)
end


fun match-ids(fields :: SD.StringDict<J.JSON>, name :: String, expected :: List<String>) -> Result<Boolean>:
  input.bind(input.field(fields, name, "$", input.words), lam(ids):
      # Sorting preserves duplicates. A repeated ID cannot compare equal to
      # the exact partition derived from the validated schedule and snapshot.
      if sorted(ids) == sorted(expected): E.right(true)
      else: E.left("$." + name + ": IDs do not match the retry incident")
      end
    end)
end

fun read-retry-plan(fields :: SD.StringDict<J.JSON>, status :: String,
    jobs :: List<batch.ResourceRequest>, kept :: List<incident.Booking>,
    ids :: List<String>, deferred :: List<incident.Booking>) -> Result<batch.Plan>:
  displaced = jobs.map(lam(job :: batch.ResourceRequest): job.base.id end).filter(
    lam(id :: String): not(ids.member(id)) end)
  untouched = deferred.map(lam(row :: incident.Booking): row.id end)
  input.bind(match-ids(fields, "retried", ids), lam(_retried):
      input.bind(match-ids(fields, "displaced", displaced), lam(_displaced):
          input.bind(match-ids(fields, "deferred_not_selected", untouched), lam(_deferred):
              input.bind(input.field(fields, "retained", "$", lam(raw, at):
                  input.decode-array(raw, at, read-claim)
                end), lam(reported :: List<Claim>):
                  if order-claims(reported) <> order-claims(kept.map(retained-claim)):
                    E.left("$.retained: retained allocations do not match the original timetable")
                  else: input.field(fields, "plan", "$", lam(raw, at): plan(raw, at, status, jobs) end)
                  end
                end)
            end)
        end)
    end)
end

fun decode-retry-report(value :: J.JSON, jobs :: List<batch.ResourceRequest>,
    kept :: List<incident.Booking>, ids :: List<String>, deferred :: List<incident.Booking>)
    -> Result<batch.Plan>:
  input.bind(input.object(value, "$"), lam(fields):
      input.bind(input.field(fields, "version", "$", input.whole), lam(version):
          if version <> 5: E.left("unsupported retry report version: " + num-to-string(version))
          else:
            input.bind(input.field(fields, "status", "$", input.word), lam(status):
                if (status == "complete") or (status == "partial"):
                  read-retry-plan(fields, status, jobs, kept, ids, deferred)
                else: E.left("$.status must be complete or partial")
                end
              end)
          end
        end)
    end)
end

fun load-retry-report(path :: String, jobs :: List<batch.ResourceRequest>,
    kept :: List<incident.Booking>, ids :: List<String>, deferred :: List<incident.Booking>)
    -> Result<batch.Plan>:
  input.bind(read-report(path), lam(value): decode-retry-report(value, jobs, kept, ids, deferred) end)
end

fun read-capacity-placement(value :: J.JSON, path :: String, jobs :: List<capacity.PoolRequest>)
    -> Result<batch.Placement>:
  base = jobs.map(lam(job :: capacity.PoolRequest): job.base end)
  input.bind(placement(value, path, base), lam(item :: batch.Placement):
    input.bind(input.object(value, path), lam(obj):
      input.bind(input.field(obj, "pool_demands", path,
        lam(raw, at): input.decode-array(raw, at, input.pool-demand) end),
        lam(demands :: List<capacity.Demand>):
          expected = capacity.sorted-demands(capacity.demands-for(item.request-id, jobs))
          if capacity.sorted-demands(demands) == expected: E.right(item)
          else: E.left(path + ".pool_demands: pool demands do not match schedule")
          end
        end)
    end)
  end)
end

fun capacity-report-plan(value :: J.JSON, path :: String, status :: String,
    jobs :: List<capacity.PoolRequest>) -> Result<batch.Plan>:
  input.bind(input.object(value, path), lam(obj):
    input.bind(input.field(obj, "placements", path, lam(raw, at):
      input.decode-array(raw, at, lam(item, entry): read-capacity-placement(item, entry, jobs) end)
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

fun decode-capacity-report(value :: J.JSON, jobs :: List<capacity.PoolRequest>) -> Result<batch.Plan>:
  input.bind(input.object(value, "$"), lam(obj):
    input.bind(input.field(obj, "version", "$", input.whole), lam(version):
      if version <> 6: E.left("unsupported capacity report version: " + num-to-string(version))
      else:
        input.bind(input.field(obj, "status", "$", input.word), lam(status):
          if (status == "complete") or (status == "partial"):
            input.field(obj, "plan", "$", lam(raw, at): capacity-report-plan(raw, at, status, jobs) end)
          else: E.left("$.status must be complete or partial")
          end
        end)
      end
    end)
  end)
end

fun load-capacity-report(path :: String, jobs :: List<capacity.PoolRequest>) -> Result<batch.Plan>:
  input.bind(read-report(path), lam(value): decode-capacity-report(value, jobs) end)
end

data PolicyEvidence:
  | policy-evidence(plan :: batch.Plan, objective :: policy.Score)
end

fun read-objective(value :: J.JSON, path :: String) -> Result<policy.Score>:
  input.bind(input.object(value, path), lam(obj):
    input.bind(input.field(obj, "tier3", path, total), lam(t3):
      input.bind(input.field(obj, "tier2", path, total), lam(t2):
        input.bind(input.field(obj, "tier1", path, total), lam(t1):
          input.bind(input.field(obj, "tier0", path, total), lam(t0):
            input.bind(input.field(obj, "changed_prior", path, total), lam(changed):
              input.bind(input.field(obj, "total_shift", path, total), lam(shift):
                E.right(policy.score(policy.counts(t3, t2, t1, t0), changed, shift))
              end)
            end)
          end)
        end)
      end)
    end)
  end)
end

fun decode-policy-report(value :: J.JSON, jobs :: List<policy.PolicyRequest>) -> Result<PolicyEvidence>:
  pooled = jobs.map(lam(job :: policy.PolicyRequest): job.base end)
  input.bind(input.object(value, "$"), lam(obj):
    input.bind(input.field(obj, "version", "$", input.whole), lam(version):
      if version <> 7: E.left("unsupported policy report version: " + num-to-string(version))
      else:
        input.bind(input.field(obj, "status", "$", input.word), lam(status):
          if (status == "complete") or (status == "partial"):
            input.bind(input.field(obj, "plan", "$", lam(raw, at):
                capacity-report-plan(raw, at, status, pooled)
              end), lam(decoded-plan):
                input.bind(input.field(obj, "objective", "$", read-objective), lam(objective):
                    E.right(policy-evidence(decoded-plan, objective))
                  end)
              end)
          else: E.left("$.status must be complete or partial")
          end
        end)
      end
    end)
  end)
end

fun load-policy-report(path :: String, jobs :: List<policy.PolicyRequest>) -> Result<PolicyEvidence>:
  input.bind(read-report(path), lam(value): decode-policy-report(value, jobs) end)
end


# Check the shape and binding of claimed effort without treating it as an
# optimality certificate. Independent replay below verifies only feasibility.
fun read-robust-effort(value :: J.JSON, path :: String, limit :: Number) -> Result<Boolean>:
  input.bind(input.object(value, path), lam(obj):
    if obj.count() <> 2: E.left(path + " requires visited and pruned")
    else:
      input.bind(input.field(obj, "visited", path, input.whole), lam(visited):
        input.bind(input.field(obj, "pruned", path, input.whole), lam(pruned):
          if (visited < 1) or (visited > limit) or (pruned < 0) or (pruned > visited):
            E.left(path + " is outside the declared state limit")
          else: E.right(true)
          end
        end)
      end)
    end
  end)
end

fun decode-robust-report(value :: J.JSON, jobs :: List<policy.PolicyRequest>,
    ids :: List<String>, digest :: String, limit :: Number) -> Result<PolicyEvidence>:
  pooled = jobs.map(lam(job :: policy.PolicyRequest): job.base end)
  input.bind(input.object(value, "$"), lam(obj):
    input.bind(input.field(obj, "version", "$", input.whole), lam(version):
      if version <> 8: E.left("unsupported robust report version: " + num-to-string(version))
      else if obj.count() <> 8: E.left("robust report has unexpected or missing fields")
      else:
        input.bind(input.field(obj, "source_sha256", "$", input.word), lam(actual):
          if actual <> digest: E.left("robust report source digest mismatch")
          else:
            input.bind(input.field(obj, "scenario_ids", "$", input.words), lam(actual-ids):
              if actual-ids <> ids.sort(): E.left("robust report scenario IDs mismatch")
              else:
                input.bind(input.field(obj, "scenario_count", "$", input.whole), lam(count):
                  if count <> ids.length(): E.left("robust report scenario count mismatch")
                  else:
                    input.bind(input.field(obj, "effort", "$", lam(raw, at):
                          read-robust-effort(raw, at, limit)
                        end), lam(_effort):
                      input.bind(input.field(obj, "status", "$", input.word), lam(status):
                        if (status == "complete") or (status == "partial"):
                          input.bind(input.field(obj, "plan", "$", lam(raw, at):
                              capacity-report-plan(raw, at, status, pooled)
                            end), lam(decoded-plan):
                              input.bind(input.field(obj, "objective", "$", read-objective), lam(objective):
                                E.right(policy-evidence(decoded-plan, objective))
                              end)
                            end)
                        else: E.left("$.status must be complete or partial")
                        end
                      end)
                    end)
                  end
                end)
              end
            end)
          end
        end)
      end
    end)
  end)
end

fun load-robust-report(path :: String, jobs :: List<policy.PolicyRequest>,
    ids :: List<String>, digest :: String, limit :: Number) -> Result<PolicyEvidence>:
  input.bind(read-report(path), lam(value): decode-robust-report(value, jobs, ids, digest, limit) end)
end

data RecoursePlanEvidence:
  | recourse-plan-evidence(plan :: batch.Plan, objective :: policy.Score, effort :: batch.SearchEffort)
end

fun recourse-objective(value :: J.JSON, path :: String) -> Result<policy.Score>:
  input.bind(input.object(value, path), lam(obj):
    if obj.count() <> 6: E.left(path + " requires exactly six score fields")
    else: read-objective(value, path)
    end
  end)
end

fun recourse-effort(value :: J.JSON, path :: String, limit :: Number) -> Result<batch.SearchEffort>:
  input.bind(read-robust-effort(value, path, limit), lam(_valid):
    input.bind(input.object(value, path), lam(obj):
      input.bind(input.field(obj, "visited", path, input.whole), lam(visited):
        input.bind(input.field(obj, "pruned", path, input.whole), lam(pruned):
          E.right(batch.search-effort(visited, pruned))
        end)
      end)
    end)
  end)
end

fun read-recourse-plan(value :: J.JSON, path :: String, jobs :: List<capacity.PoolRequest>,
    limit :: Number) -> Result<RecoursePlanEvidence>:
  input.bind(input.object(value, path), lam(obj):
    if obj.count() <> 4: E.left(path + " requires status, plan, objective and effort")
    else:
      input.bind(input.field(obj, "status", path, input.word), lam(status):
        if (status <> "complete") and (status <> "partial"): E.left(path + ".status is invalid")
        else:
          input.bind(input.field(obj, "plan", path, lam(raw, at):
            input.bind(input.object(raw, at), lam(plan-fields):
              if plan-fields.count() <> 3: E.left(at + " requires exactly three plan fields")
              else: capacity-report-plan(raw, at, status, jobs)
              end
            end)
          end), lam(decoded-plan):
            input.bind(input.field(obj, "objective", path, recourse-objective), lam(score):
              input.bind(input.field(obj, "effort", path, lam(raw, at): recourse-effort(raw, at, limit) end), lam(effort):
                E.right(recourse-plan-evidence(decoded-plan, score, effort))
              end)
            end)
          end)
        end
      end)
    end
  end)
end

fun read-churn(value :: J.JSON, path :: String) -> Result<robust.Churn>:
  input.bind(input.object(value, path), lam(obj):
    if obj.count() <> 3: E.left(path + " requires moved, removed and added")
    else:
      input.bind(input.field(obj, "moved", path, total), lam(moved):
        input.bind(input.field(obj, "removed", path, total), lam(removed):
          input.bind(input.field(obj, "added", path, total), lam(added):
            E.right(robust.churn(moved, removed, added))
          end)
        end)
      end)
    end
  end)
end

fun read-world(value :: J.JSON, path :: String, jobs :: List<capacity.PoolRequest>,
    limit :: Number) -> Result<robust.WorldResult>:
  input.bind(input.object(value, path), lam(obj):
    if obj.count() <> 3: E.left(path + " requires id, result and churn")
    else:
      input.bind(input.field(obj, "id", path, input.word), lam(id):
        input.bind(input.field(obj, "result", path, lam(raw, at):
          read-recourse-plan(raw, at, jobs, limit) end), lam(result):
          input.bind(input.field(obj, "churn", path, read-churn), lam(changes):
            E.right(robust.world-result(id, result.plan, result.objective, changes, result.effort))
          end)
        end)
      end)
    end
  end)
end

fun decode-recourse-report(value :: J.JSON, jobs :: List<policy.PolicyRequest>,
    ids :: List<String>, digest :: String, limit :: Number) -> Result<robust.RecourseReport>:
  pooled = jobs.map(lam(job :: policy.PolicyRequest): job.base end)
  input.bind(input.object(value, "$"), lam(obj):
    input.bind(input.field(obj, "version", "$", input.whole), lam(version):
      if version <> 9: E.left("unsupported recourse report version")
      else if obj.count() <> 8: E.left("recourse report has unexpected or missing fields")
      else:
        input.bind(input.field(obj, "source_sha256", "$", input.word), lam(actual):
          if actual <> digest: E.left("recourse report source digest mismatch")
          else:
            input.bind(input.field(obj, "status", "$", input.word), lam(status):
              if status <> "certified": E.left("recourse report is not certified")
              else:
                input.bind(input.field(obj, "common", "$", lam(raw, at):
                  read-recourse-plan(raw, at, pooled, limit) end), lam(common):
                  input.bind(input.field(obj, "worlds", "$", lam(raw, at):
                    cases (J.JSON) raw:
                      | j-arr(items) =>
                        if items.length() <> ids.length(): E.left(at + " scenario count mismatch")
                        else: input.decode-array(raw, at, lam(item, item-path): read-world(item, item-path, pooled, limit) end)
                        end
                      | else => E.left(at + " must be an array")
                    end
                  end), lam(worlds :: List<robust.WorldResult>):
                    if worlds.map(lam(world :: robust.WorldResult): world.id end) <> ids.sort():
                      E.left("recourse report scenario IDs mismatch")
                    else:
                      input.bind(input.field(obj, "worst", "$", recourse-objective), lam(worst):
                        input.bind(input.field(obj, "max_churn", "$", total), lam(maximum):
                          input.bind(input.field(obj, "total_visited", "$", total), lam(used):
                            E.right(robust.recourse-certified(common.plan, common.objective,
                              common.effort, worlds, worst, maximum, used))
                          end)
                        end)
                      end)
                    end
                  end)
                end)
              end
            end)
          end
        end)
      end
    end)
  end)
end

fun load-recourse-report(path :: String, jobs :: List<policy.PolicyRequest>,
    ids :: List<String>, digest :: String, limit :: Number) -> Result<robust.RecourseReport>:
  input.bind(read-report(path), lam(value): decode-recourse-report(value, jobs, ids, digest, limit) end)
end
