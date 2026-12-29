provide *
provide-types *

import file("batch.arr") as batch
import file("capacity.arr") as capacity
import file("priority.arr") as policy
import file("rooms.arr") as rooms
import file("repair.arr") as repair
import file("verify.arr") as verify

# A scenario adds only fixed disruptions to the same immutable baseline.
# Its holds never coexist with another scenario's holds.
data RoomClosure:
  | room-closure(room-id :: String, blocked :: repair.Interval)
end

data Scenario:
  | scenario(id :: String, closures :: List<RoomClosure>,
      equipment-holds :: List<batch.ResourceBooking>, pool-holds :: List<capacity.Held>)
end

data Scene:
  | scene(id :: String, catalog :: List<rooms.Room>,
      equipment-holds :: List<batch.ResourceBooking>, pool-holds :: List<capacity.Held>)
end

data PreparedScene:
  | prepared-scene(options :: List<batch.Choices>, conflict :: batch.Conflict)
end

data Preparation:
  | prepared(scenes :: List<PreparedScene>)
  | preparation-error(reason :: String)
end

data RobustReport:
  | robust-report(scenario-ids :: List<String>, result :: policy.PolicyReport)
end

fun join-lists<a>(first :: List<a>, second :: List<a>) -> List<a>:
  cases (List) first:
    | empty => second
    | link(item, rest) => link(item, join-lists(rest, second))
  end
end

fun closure-error(closures :: List<RoomClosure>, catalog :: List<rooms.Room>) -> Option<String>:
  cases (List) closures:
    | empty => none
    | link(item, rest) =>
      if not(catalog.any(lam(room :: rooms.Room): room.id == item.room-id end)):
        some("unknown closure room: " + item.room-id)
      else if not(repair.valid-span(item.blocked)):
        some("invalid room closure: " + item.room-id)
      else: closure-error(rest, catalog)
      end
  end
end

fun blank-id(id :: String) -> Boolean:
  string-explode(id).all(lam(character :: String):
    [list: " ", "\t", "\n", "\r", "\u000b", "\u000c", "\u00a0"].member(character)
  end)
end

fun scenario-error(scenarios :: List<Scenario>, catalog :: List<rooms.Room>,
    seen :: List<String>) -> Option<String>:
  cases (List) scenarios:
    | empty => none
    | link(item, rest) =>
      if blank-id(item.id): some("scenario ID must not be blank")
      else if seen.member(item.id): some("duplicate scenario ID: " + item.id)
      else if item.closures.length() > 64: some("at most 64 room closures per scenario")
      else:
        cases (Option) closure-error(item.closures, catalog):
          | some(reason) => some(item.id + ": " + reason)
          | none => scenario-error(rest, catalog, link(item.id, seen))
        end
      end
  end
end

fun scenario-domain(scenarios :: List<Scenario>, catalog :: List<rooms.Room>) -> Option<String>:
  if is-empty(scenarios) or (scenarios.length() > 8):
    some("robust planning requires 1..8 scenarios")
  else: scenario-error(scenarios, catalog, empty)
  end
end

fun materialize(item :: Scenario, catalog :: List<rooms.Room>,
    equipment :: List<batch.ResourceBooking>, held :: List<capacity.Held>) -> Scene:
  altered = catalog.map(lam(venue :: rooms.Room):
    closing = item.closures.filter(lam(closure :: RoomClosure): closure.room-id == venue.id end)
    extra = closing.map(lam(closure :: RoomClosure): closure.blocked end)
    rooms.venue(venue.id, venue.seats, venue.equipment, join-lists(venue.blocked, extra))
  end)
  scene(item.id, altered, join-lists(equipment, item.equipment-holds),
    join-lists(held, item.pool-holds))
end

# Validate and enumerate each scenario separately. All fixed constraints are
# applied to the options before the shared search; capacity conflicts then
# remain scenario-local when multiple placements overlap.
fun prepare-scenes(scenes :: List<Scene>, jobs :: List<capacity.PoolRequest>,
    pools :: List<capacity.Pool>, limit :: Number, acc :: List<PreparedScene>) -> Preparation:
  cases (List) scenes:
    | empty => prepared(acc.reverse())
    | link(current, rest) =>
      cases (Option) capacity.invalid-pools(jobs, pools, current.pool-holds):
        | some(reason) => preparation-error(current.id + ": " + reason)
        | none =>
          base = jobs.map(lam(job :: capacity.PoolRequest): job.base end)
          pooled = capacity.pool-conflict(jobs, pools, current.pool-holds)
          batch.with-resources(base, current.catalog, current.equipment-holds, limit,
            "state limit", lam(reason): preparation-error(current.id + ": " + reason) end,
            lam(_before, options, _budget, exclusive):
              available = options.map(lam(choice :: batch.Choices):
                batch.choices(choice.id, choice.preferred,
                  choice.options.filter(lam(slot :: batch.Placement): not(pooled(slot, empty)) end))
              end)
              conflict = lam(slot :: batch.Placement, placed :: List<batch.Placement>):
                exclusive(slot, placed) or pooled(slot, placed)
              end
              prepare-scenes(rest, jobs, pools, limit, link(prepared-scene(available, conflict), acc))
            end)
      end
  end
end

fun in-every-scene(slot :: batch.Placement, scenes :: List<PreparedScene>) -> Boolean:
  scenes.all(lam(item :: PreparedScene):
    item.options.any(lam(choice :: batch.Choices):
      (choice.id == slot.request-id) and choice.options.member(slot)
    end)
  end)
end

fun robust-choices(first :: List<batch.Choices>, scenes :: List<PreparedScene>,
    jobs :: List<policy.PolicyRequest>) -> List<policy.PolicyChoice>:
  first.map(lam(choice :: batch.Choices):
    policy.policy-choice(batch.choices(choice.id, choice.preferred,
      choice.options.filter(lam(slot :: batch.Placement): in-every-scene(slot, scenes) end)),
      policy.priority-for(choice.id, jobs))
  end)
end

fun plan-robust(jobs :: List<policy.PolicyRequest>, catalog :: List<rooms.Room>,
    equipment :: List<batch.ResourceBooking>, pools :: List<capacity.Pool>,
    held :: List<capacity.Held>, scenarios :: List<Scenario>, limit :: Number) -> RobustReport:
  cases (Option) scenario-domain(scenarios, catalog):
    | some(reason) => robust-report(empty, policy.policy-rejected(reason))
    | none =>
      ids = scenarios.map(lam(item :: Scenario): item.id end).sort()
      cases (Option) policy.policy-error(jobs):
        | some(reason) => robust-report(ids, policy.policy-rejected(reason))
        | none =>
          domain = scenarios.map(lam(item :: Scenario): materialize(item, catalog, equipment, held) end)
          pooled-jobs = jobs.map(lam(item :: policy.PolicyRequest): item.base end)
          cases (Preparation) prepare-scenes(domain, pooled-jobs, pools, limit, empty):
            | preparation-error(reason) => robust-report(ids, policy.policy-rejected(reason))
            | prepared(scenes) =>
              cases (List) scenes:
                | empty => robust-report(ids, policy.policy-rejected("missing prepared scenarios"))
                | link(first, _) =>
                  choices = robust-choices(first.options, scenes, jobs)
                  result = policy.solve-policy(choices, limit,
                    lam(slot :: batch.Placement, placed :: List<batch.Placement>):
                      scenes.any(lam(item :: PreparedScene): item.conflict(slot, placed) end)
                    end)
                  robust-report(ids, result)
              end
          end
      end
  end
end

# Enumerate the common optimal cohort only. World-conditional optimization
# is a separate next stage; the existing v9 first-baseline recourse remains
# unchanged. Every candidate is feasible under every prepared scenario.
data RobustTiesReport:
  | robust-ties-report(scenario-ids :: List<String>, result :: policy.TiesReport)
end

fun plan-robust-ties(jobs :: List<policy.PolicyRequest>, catalog :: List<rooms.Room>,
    equipment :: List<batch.ResourceBooking>, pools :: List<capacity.Pool>,
    held :: List<capacity.Held>, scenarios :: List<Scenario>, limit :: Number) -> RobustTiesReport:
  cases (Option) scenario-domain(scenarios, catalog):
    | some(reason) => robust-ties-report(empty, policy.ties-rejected(reason))
    | none =>
      ids = scenarios.map(lam(item :: Scenario): item.id end).sort()
      cases (Option) policy.policy-error(jobs):
        | some(reason) => robust-ties-report(ids, policy.ties-rejected(reason))
        | none =>
          domain = scenarios.map(lam(item :: Scenario): materialize(item, catalog, equipment, held) end)
          pooled-jobs = jobs.map(lam(item :: policy.PolicyRequest): item.base end)
          cases (Preparation) prepare-scenes(domain, pooled-jobs, pools, limit, empty):
            | preparation-error(reason) => robust-ties-report(ids, policy.ties-rejected(reason))
            | prepared(scenes) =>
              cases (List) scenes:
                | empty => robust-ties-report(ids, policy.ties-rejected("missing prepared scenarios"))
                | link(first, _) =>
                  choices = robust-choices(first.options, scenes, jobs)
                  result = policy.solve-policy-ties(choices, limit,
                    lam(slot :: batch.Placement, placed :: List<batch.Placement>):
                      scenes.any(lam(item :: PreparedScene): item.conflict(slot, placed) end)
                    end)
                  robust-ties-report(ids, result)
              end
          end
      end
  end
end

# Independent replay never consults prepared choices or search predicates.
# Instead, it revalidates the same supplied complete plan and score against
# each scenario's own fixed reservations, geometry and event-sweep capacity.
fun check-scenes(plan :: batch.Plan, claimed :: policy.Score,
    jobs :: List<policy.PolicyRequest>, pools :: List<capacity.Pool>,
    scenes :: List<Scene>, last :: verify.Verification) -> verify.Verification:
  cases (List) scenes:
    | empty => last
    | link(current, rest) =>
      cases (verify.Verification) policy.check-policy(plan, claimed, jobs,
          current.catalog, current.equipment-holds, pools, current.pool-holds):
        | failed(reason) => verify.failed(current.id + ": " + reason)
        | feasible(count, shift) =>
          check-scenes(plan, claimed, jobs, pools, rest, verify.feasible(count, shift))
      end
  end
end

fun check-robust(plan :: batch.Plan, claimed :: policy.Score,
    jobs :: List<policy.PolicyRequest>, catalog :: List<rooms.Room>,
    equipment :: List<batch.ResourceBooking>, pools :: List<capacity.Pool>,
    held :: List<capacity.Held>, scenarios :: List<Scenario>) -> verify.Verification:
  cases (Option) scenario-domain(scenarios, catalog):
    | some(reason) => verify.failed(reason)
    | none =>
      domain = scenarios.map(lam(item :: Scenario): materialize(item, catalog, equipment, held) end)
      check-scenes(plan, claimed, jobs, pools, domain, verify.failed("missing scenarios"))
  end
end

# Scenario-local recourse is conditional on the verified common baseline.
# Every world gets the same priority tiers, but its prior is that baseline.
# This is not a jointly optimized two-stage policy.
data Churn:
  | churn(moved :: Number, removed :: Number, added :: Number)
end

data WorldResult:
  | world-result(id :: String, plan :: batch.Plan, objective :: policy.Score,
      changes :: Churn, effort :: batch.SearchEffort)
end

data RecourseReport:
  | recourse-certified(common :: batch.Plan, common-score :: policy.Score,
      common-effort :: batch.SearchEffort, worlds :: List<WorldResult>,
      worst :: policy.Score, max-churn :: Number, total-visited :: Number)
  | recourse-unproved(total-visited :: Number)
  | recourse-rejected(reason :: String)
end

fun prior-placement(id :: String, slots :: List<batch.Placement>) -> Option<batch.Placement>:
  cases (List) slots:
    | empty => none
    | link(slot, rest) =>
      if slot.request-id == id: some(slot)
      else: prior-placement(id, rest)
      end
  end
end

fun rebase-priors(jobs :: List<policy.PolicyRequest>, slots :: List<batch.Placement>)
    -> List<policy.PolicyRequest>:
  jobs.map(lam(job :: policy.PolicyRequest):
    policy.policy-request(job.base, job.tier, prior-placement(job.base.base.base.id, slots))
  end)
end

fun count-churn(before :: List<batch.Placement>, after :: List<batch.Placement>) -> Churn:
  moved = before.filter(lam(old :: batch.Placement):
    cases (Option) prior-placement(old.request-id, after):
      | none => false
      | some(next) => next <> old
    end
  end).length()
  removed = before.filter(lam(old :: batch.Placement):
    prior-placement(old.request-id, after) == none
  end).length()
  added = after.filter(lam(next :: batch.Placement):
    prior-placement(next.request-id, before) == none
  end).length()
  churn(moved, removed, added)
end

fun churn-total(value :: Churn) -> Number:
  value.moved + value.removed + value.added
end

fun ordered-scenarios(scenarios :: List<Scenario>) -> List<Scenario>:
  scenarios.sort-by(lam(a :: Scenario, b :: Scenario): a.id < b.id end,
    lam(a :: Scenario, b :: Scenario): a.id == b.id end)
end

fun worse-score(a :: policy.Score, b :: policy.Score) -> policy.Score:
  if policy.better(a, b): b else: a end
end

fun solve-worlds(pending :: List<Scenario>, jobs :: List<policy.PolicyRequest>,
    catalog :: List<rooms.Room>, equipment :: List<batch.ResourceBooking>,
    pools :: List<capacity.Pool>, held :: List<capacity.Held>,
    common :: batch.Plan, baseline-slots :: List<batch.Placement>,
    common-score :: policy.Score, common-effort :: batch.SearchEffort,
    limit :: Number, used :: Number, acc :: List<WorldResult>,
    worst :: Option<policy.Score>, maximum :: Number) -> RecourseReport:
  cases (List) pending:
    | empty =>
      cases (Option) worst:
        | none => recourse-rejected("missing recourse worlds")
        | some(score) => recourse-certified(common, common-score, common-effort,
            acc.reverse(), score, maximum, used)
      end
    | link(item, rest) =>
      if used >= limit: recourse-unproved(used)
      else:
        domain = materialize(item, catalog, equipment, held)
        result = policy.plan-policy(jobs, domain.catalog, domain.equipment-holds,
          pools, domain.pool-holds, limit - used)
        cases (policy.PolicyReport) result:
          | policy-rejected(reason) => recourse-rejected(item.id + ": " + reason)
          | policy-unproved(effort) => recourse-unproved(used + effort.visited)
          | policy-certified(plan, objective, effort) =>
            cases (batch.Plan) plan:
              | solved(slots, _, _) =>
                changes = count-churn(baseline-slots, slots)
                next-worst = cases (Option) worst:
                  | none => objective
                  | some(previous) => worse-score(previous, objective)
                end
                next-max = if churn-total(changes) > maximum: churn-total(changes)
                  else: maximum end
                world = world-result(item.id, plan, objective, changes, effort)
                solve-worlds(rest, jobs, catalog, equipment, pools, held, common,
                  baseline-slots, common-score, common-effort, limit,
                  used + effort.visited, link(world, acc), some(next-worst), next-max)
              | else => recourse-rejected("missing completed world plan")
            end
        end
      end
  end
end

fun plan-recourse(jobs :: List<policy.PolicyRequest>, catalog :: List<rooms.Room>,
    equipment :: List<batch.ResourceBooking>, pools :: List<capacity.Pool>,
    held :: List<capacity.Held>, scenarios :: List<Scenario>, limit :: Number) -> RecourseReport:
  common = plan-robust(jobs, catalog, equipment, pools, held, scenarios, limit)
  cases (policy.PolicyReport) common.result:
    | policy-rejected(reason) => recourse-rejected(reason)
    | policy-unproved(effort) => recourse-unproved(effort.visited)
    | policy-certified(plan, objective, effort) =>
      cases (batch.Plan) plan:
        | solved(slots, _, _) =>
          solve-worlds(ordered-scenarios(scenarios), rebase-priors(jobs, slots),
            catalog, equipment, pools, held, plan, slots, objective, effort, limit,
            effort.visited, empty, none, 0)
        | else => recourse-rejected("missing completed common plan")
      end
  end
end

fun valid-effort(value :: batch.SearchEffort) -> Boolean:
  num-is-integer(value.visited) and num-is-integer(value.pruned) and
    (value.visited > 0) and (value.pruned >= 0) and (value.pruned <= value.visited)
end

# Independent feasibility/score replay. The state count is an accounting
# witness, not proof of optimum on its own. The checker does not call search.
fun check-worlds(worlds :: List<WorldResult>, pending :: List<Scenario>,
    jobs :: List<policy.PolicyRequest>, baseline-slots :: List<batch.Placement>,
    catalog :: List<rooms.Room>, equipment :: List<batch.ResourceBooking>,
    pools :: List<capacity.Pool>, held :: List<capacity.Held>,
    used :: Number, worst :: Option<policy.Score>, maximum :: Number,
    claimed-worst :: policy.Score, claimed-max :: Number, claimed-used :: Number) -> Boolean:
  cases (List) pending:
    | empty => is-empty(worlds) and (used == claimed-used) and
        (worst == some(claimed-worst)) and (maximum == claimed-max)
    | link(item, rest) =>
      cases (List) worlds:
        | empty => false
        | link(world, later) =>
          if (world.id <> item.id) or not(valid-effort(world.effort)): false
          else:
            domain = materialize(item, catalog, equipment, held)
            cases (verify.Verification) policy.check-policy(world.plan, world.objective,
                jobs, domain.catalog, domain.equipment-holds, pools, domain.pool-holds):
              | failed(_) => false
              | feasible(_, _) =>
                cases (batch.Plan) world.plan:
                  | solved(slots, _, _) =>
                    changes = count-churn(baseline-slots, slots)
                    next-worst = cases (Option) worst:
                      | none => world.objective
                      | some(previous) => worse-score(previous, world.objective)
                    end
                    next-max = if churn-total(changes) > maximum: churn-total(changes)
                      else: maximum end
                    (changes == world.changes) and
                      check-worlds(later, rest, jobs, baseline-slots, catalog, equipment,
                        pools, held, used + world.effort.visited, some(next-worst), next-max,
                        claimed-worst, claimed-max, claimed-used)
                  | else => false
                end
            end
          end
      end
  end
end

fun check-recourse(value :: RecourseReport, jobs :: List<policy.PolicyRequest>,
    catalog :: List<rooms.Room>, equipment :: List<batch.ResourceBooking>,
    pools :: List<capacity.Pool>, held :: List<capacity.Held>,
    scenarios :: List<Scenario>, limit :: Number) -> Boolean:
  cases (RecourseReport) value:
    | recourse-certified(common, objective, effort, worlds, worst, maximum, used) =>
      if not(rooms.positive-integer(limit)) or (limit > 100000) or
          not(valid-effort(effort)) or (used > limit): false
      else:
        cases (verify.Verification) check-robust(common, objective, jobs, catalog,
            equipment, pools, held, scenarios):
          | failed(_) => false
          | feasible(_, _) =>
            cases (batch.Plan) common:
              | solved(slots, _, _) =>
                check-worlds(worlds, ordered-scenarios(scenarios), rebase-priors(jobs, slots),
                  slots, catalog, equipment, pools, held, effort.visited, none, 0, worst, maximum, used)
              | else => false
            end
        end
      end
    | else => false
  end
end

# Joint recourse is a distinct native API. Each world's policy score is
# independently maximized relative to that common plan; among tied world
# optima choose minimum actual moved/removed/added churn, then canonical
# order. This never sacrifices an eligible request merely to reduce churn.
data JointCandidate:
  | joint-candidate(common :: batch.Plan, worlds :: List<WorldResult>,
      worst :: policy.Score, max-churn :: Number)
end

data JointSummary:
  | joint-summary(common :: batch.Plan, worst :: policy.Score,
      max-churn :: Number, visited :: Number)
end

data JointReport:
  | joint-certified(common-score :: policy.Score, cohort-effort :: batch.SearchEffort,
      selected :: JointCandidate, evaluated :: List<JointSummary>, total-visited :: Number)
  | joint-unproved(total-visited :: Number)
  | joint-rejected(reason :: String)
end

data CandidateReport:
  | candidate-certified(candidate :: JointCandidate, total-visited :: Number)
  | candidate-unproved(total-visited :: Number)
  | candidate-rejected(reason :: String)
end

fun best-world-tie(plans :: List<batch.Plan>, baseline :: List<batch.Placement>,
    objective :: policy.Score, id :: String, effort :: batch.SearchEffort) -> Option<WorldResult>:
  plans.foldl(lam(plan :: batch.Plan, best :: Option<WorldResult>):
    cases (batch.Plan) plan:
      | solved(slots, _, _) =>
        changes = count-churn(baseline, slots)
        candidate = world-result(id, plan, objective, changes, effort)
        cases (Option) best:
          | none => some(candidate)
          | some(previous) =>
            if churn-total(changes) < churn-total(previous.changes): some(candidate)
            else: best
            end
        end
      | else => best
    end
  end, none)
end

fun solve-candidate-worlds(ids :: List<String>, pending :: List<PreparedScene>,
    jobs :: List<policy.PolicyRequest>, baseline :: batch.Plan,
    slots :: List<batch.Placement>, limit :: Number, used :: Number,
    accumulated :: List<WorldResult>, worst :: Option<policy.Score>, maximum :: Number) -> CandidateReport:
  cases (List) pending:
    | empty =>
      if not(is-empty(ids)): candidate-rejected("scenario preparation count disagrees")
      else:
        cases (Option) worst:
          | none => candidate-rejected("missing joint worlds")
          | some(score) => candidate-certified(
              joint-candidate(baseline, accumulated.reverse(), score, maximum), used)
        end
      end
    | link(prepared-world, rest) =>
      cases (List) ids:
        | empty => candidate-rejected("scenario preparation count disagrees")
        | link(id, later) =>
          if used >= limit: candidate-unproved(used)
          else:
            choices = prepared-world.options.map(lam(choice :: batch.Choices):
              policy.policy-choice(choice, policy.priority-for(choice.id, jobs))
            end)
            result = policy.solve-policy-ties(choices, limit - used, prepared-world.conflict)
            cases (policy.TiesReport) result:
              | ties-rejected(reason) => candidate-rejected(id + ": " + reason)
              | ties-unproved(effort) => candidate-unproved(used + effort.visited)
              | ties-certified(plans, objective, effort) =>
                cases (Option) best-world-tie(plans, slots, objective, id, effort):
                  | none => candidate-rejected("missing world optimum")
                  | some(world) =>
                    next-worst = cases (Option) worst:
                      | none => objective
                      | some(previous) => worse-score(previous, objective)
                    end
                    next-max = num-max(maximum, churn-total(world.changes))
                    solve-candidate-worlds(later, rest, jobs, baseline, slots,
                      limit, used + effort.visited, link(world, accumulated),
                      some(next-worst), next-max)
                end
            end
          end
      end
  end
end

fun better-joint(next :: JointCandidate, previous :: JointCandidate) -> Boolean:
  policy.better(next.worst, previous.worst) or
    ((next.worst == previous.worst) and (next.max-churn < previous.max-churn))
end

fun select-joint-candidate(pending :: List<batch.Plan>, ids :: List<String>,
    scenes :: List<PreparedScene>, jobs :: List<policy.PolicyRequest>,
    common-score :: policy.Score, cohort-effort :: batch.SearchEffort,
    limit :: Number, used :: Number, best :: Option<JointCandidate>,
    summaries :: List<JointSummary>) -> JointReport:
  cases (List) pending:
    | empty =>
      cases (Option) best:
        | none => joint-rejected("missing common optimum cohort")
        | some(selected) => joint-certified(common-score, cohort-effort,
            selected, summaries.reverse(), used)
      end
    | link(baseline, rest) =>
      if used >= limit: joint-unproved(used)
      else:
        cases (batch.Plan) baseline:
          | solved(slots, _, _) =>
            result = solve-candidate-worlds(ids, scenes, rebase-priors(jobs, slots),
              baseline, slots, limit, used, empty, none, 0)
            cases (CandidateReport) result:
              | candidate-rejected(reason) => joint-rejected(reason)
              | candidate-unproved(spent) => joint-unproved(spent)
              | candidate-certified(candidate, spent) =>
                next-best = cases (Option) best:
                  | none => some(candidate)
                  | some(previous) =>
                    if better-joint(candidate, previous): some(candidate)
                    else: best
                    end
                end
                summary = joint-summary(baseline, candidate.worst, candidate.max-churn, spent - used)
                select-joint-candidate(rest, ids, scenes, jobs, common-score, cohort-effort,
                  limit, spent, next-best, link(summary, summaries))
            end
          | else => joint-rejected("missing completed common plan")
        end
      end
  end
end

fun plan-joint-recourse(jobs :: List<policy.PolicyRequest>, catalog :: List<rooms.Room>,
    equipment :: List<batch.ResourceBooking>, pools :: List<capacity.Pool>,
    held :: List<capacity.Held>, scenarios :: List<Scenario>, limit :: Number) -> JointReport:
  cases (Option) scenario-domain(scenarios, catalog):
    | some(reason) => joint-rejected(reason)
    | none =>
      cases (Option) policy.policy-error(jobs):
        | some(reason) => joint-rejected(reason)
        | none =>
          ordered = ordered-scenarios(scenarios)
          ids = ordered.map(lam(item :: Scenario): item.id end)
          domain = ordered.map(lam(item :: Scenario): materialize(item, catalog, equipment, held) end)
          pooled-jobs = jobs.map(lam(item :: policy.PolicyRequest): item.base end)
          cases (Preparation) prepare-scenes(domain, pooled-jobs, pools, limit, empty):
            | preparation-error(reason) => joint-rejected(reason)
            | prepared(scenes) =>
              cases (List) scenes:
                | empty => joint-rejected("missing prepared scenarios")
                | link(first, _) =>
                  choices = robust-choices(first.options, scenes, jobs)
                  common = policy.solve-policy-ties(choices, limit,
                    lam(slot :: batch.Placement, placed :: List<batch.Placement>):
                      scenes.any(lam(item :: PreparedScene): item.conflict(slot, placed) end)
                    end)
                  cases (policy.TiesReport) common:
                    | ties-rejected(reason) => joint-rejected(reason)
                    | ties-unproved(effort) => joint-unproved(effort.visited)
                    | ties-certified(plans, objective, effort) =>
                      select-joint-candidate(plans, ids, scenes, jobs, objective, effort,
                        limit, effort.visited, none, empty)
                  end
              end
          end
      end
  end
end

# Independent feasibility and accounting replay for a native joint result.
# The summary of every common plan is checked against the original worlds;
# only the selected candidate has full world witnesses. A deterministic
# whole-search replay must additionally bind the entire cohort and ranking.
fun better-summary(next :: JointSummary, previous :: JointSummary) -> Boolean:
  policy.better(next.worst, previous.worst) or
    ((next.worst == previous.worst) and (next.max-churn < previous.max-churn))
end

fun check-joint(value :: JointReport, jobs :: List<policy.PolicyRequest>,
    catalog :: List<rooms.Room>, equipment :: List<batch.ResourceBooking>,
    pools :: List<capacity.Pool>, held :: List<capacity.Held>,
    scenarios :: List<Scenario>, limit :: Number) -> Boolean:
  cases (JointReport) value:
    | joint-certified(score, effort, selected, evaluated, used) =>
      if not(rooms.positive-integer(limit)) or (limit > 100000) or
          not(valid-effort(effort)) or (used > limit) or is-empty(evaluated): false
      else:
        checked = evaluated.all(lam(item :: JointSummary):
          if not(rooms.positive-integer(item.visited)) or
              not(num-is-integer(item.max-churn)) or (item.max-churn < 0): false
          else:
            cases (verify.Verification) check-robust(item.common, score, jobs, catalog,
                equipment, pools, held, scenarios):
              | failed(_) => false
              | feasible(_, _) => true
            end
          end
        end)
        counted = effort.visited + evaluated.foldl(lam(item :: JointSummary, total :: Number):
          total + item.visited
        end, 0)
        winner = evaluated.foldl(lam(item :: JointSummary, best :: Option<JointSummary>):
          cases (Option) best:
            | none => some(item)
            | some(previous) => if better-summary(item, previous): some(item) else: best end
          end
        end, none)
        if not(checked) or (counted <> used): false
        else:
          cases (Option) winner:
            | none => false
            | some(best) =>
              if (best.common <> selected.common) or (best.worst <> selected.worst) or
                  (best.max-churn <> selected.max-churn) or
                  (evaluated.filter(lam(item :: JointSummary): item.common == selected.common end).length() <> 1):
                false
              else:
                cases (batch.Plan) selected.common:
                  | solved(slots, _, _) =>
                    check-worlds(selected.worlds, ordered-scenarios(scenarios),
                      rebase-priors(jobs, slots), slots, catalog, equipment, pools, held,
                      0, none, 0, selected.worst, selected.max-churn, best.visited)
                  | else => false
                end
              end
          end
        end
      end
    | else => false
  end
end
