import file("../src/priority.arr") as policy
import file("../src/robust.arr") as robust
import file("../src/capacity.arr") as capacity
import file("../src/batch.arr") as batch
import file("../src/rooms.arr") as rooms
import file("../src/repair.arr") as repair
import file("../src/verify.arr") as verify

catalog = [list: rooms.venue("Alpha", 20, empty, empty)]
pools = [list: capacity.pool("kit", 1)]

fun make-job(id :: String, start :: Number, stop :: Number, duration :: Number,
    preferred :: Number, tier :: Number, prior :: Option<batch.Placement>) -> policy.PolicyRequest:
  policy.policy-request(capacity.pool-request(batch.resource-request(batch.request(id,
    rooms.meeting(repair.span(start, stop), duration, preferred, 4, empty)), empty),
    [list: capacity.demand("kit", 1)]), tier, prior)
end

fun report(jobs :: List<policy.PolicyRequest>, fuel :: Number) -> policy.PolicyReport:
  policy.plan-policy(jobs, catalog, empty, pools, empty, fuel)
end

fun plan-of(value :: policy.PolicyReport) -> batch.Plan:
  cases (policy.PolicyReport) value:
    | policy-certified(plan, _, _) => plan
    | policy-unproved(_) => batch.search-limit
    | policy-rejected(reason) => batch.invalid-batch(reason)
  end
end

fun score-of(value :: policy.PolicyReport) -> policy.Score:
  cases (policy.PolicyReport) value:
    | policy-certified(_, objective, _) => objective
    | else => policy.score(policy.counts(-1, -1, -1, -1), -1, -1)
  end
end

check "higher priority wins over multiple lower placements":
  high = make-job("H", 0, 2, 2, 0, 3, none)
  low-a = make-job("A", 0, 1, 1, 0, 0, none)
  low-b = make-job("B", 1, 2, 1, 1, 0, none)
  result = report([list: low-a, high, low-b], 1000)
  plan-of(result) is batch.solved([list: batch.scheduled("H", "Alpha", 0, 2)], [list: "A", "B"], 0)
  score-of(result) is policy.score(policy.counts(1, 0, 0, 0), 0, 0)
  plan-of(report([list: low-b, high, low-a], 1000)) is plan-of(result)
end

check "preserve same-tier incumbent before preference shift and count omissions":
  previous = batch.scheduled("A", "Alpha", 1, 2)
  a = make-job("A", 0, 2, 1, 0, 1, some(previous))
  result = report([list: a], 100)
  plan-of(result) is batch.solved([list: previous], empty, 1)
  score-of(result) is policy.score(policy.counts(0, 0, 1, 0), 0, 1)
  b = make-job("B", 1, 2, 1, 1, 3, none)
  moved = report([list: a, b], 100)
  plan-of(moved) is batch.solved([list: batch.scheduled("A", "Alpha", 0, 1),
      batch.scheduled("B", "Alpha", 1, 2)], empty, 0)
  score-of(moved) is policy.score(policy.counts(1, 0, 1, 0), 1, 0)
  fixed-a = make-job("A", 1, 2, 1, 1, 1, some(previous))
  omitted = report([list: fixed-a, b], 100)
  score-of(omitted) is policy.score(policy.counts(1, 0, 0, 0), 1, 0)
  plan-of(report([list: fixed-a, b], 1)) is batch.search-limit
end

check "invalid prior and tier are refused":
  plan-of(report([list: make-job("A", 0, 2, 1, 0, 4, none)], 100)) is
    batch.invalid-batch("priority tier must be 0..3: A")
  plan-of(report([list: make-job("A", 0, 2, 1, 0, 1,
    some(batch.scheduled("wrong", "Alpha", 0, 1)))], 100)) is
    batch.invalid-batch("invalid prior placement: A")
  plan-of(report([list: make-job("A", 0, 2, 1, 0, 1,
    some(batch.scheduled("A", "Alpha", 1, 1)))], 100)) is
    batch.invalid-batch("invalid prior placement: A")
end

check "independent verifier recomputes policy, not claimed optimality":
  previous = batch.scheduled("A", "Alpha", 1, 2)
  jobs = [list: make-job("A", 0, 2, 1, 0, 1, some(previous))]
  result = report(jobs, 100)
  policy.check-policy(plan-of(result), score-of(result), jobs, catalog, empty, pools, empty) is
    verify.feasible(1, 1)
  policy.check-policy(plan-of(result), policy.score(policy.counts(0, 0, 1, 0), 1, 1),
    jobs, catalog, empty, pools, empty) is verify.failed("policy score disagrees with placement evidence")
  alternative = batch.solved([list: batch.scheduled("A", "Alpha", 0, 1)], empty, 0)
  policy.check-policy(alternative, policy.score(policy.counts(0, 0, 1, 0), 1, 0),
    jobs, catalog, empty, pools, empty) is verify.feasible(1, 0)
end

# Independent exhaustive reference: construct all leaves with a per-minute
# occupancy predicate (one room/one pool) and score only at complete leaves.
# Never use the production branch score, bound or pruning function.
data Leaf:
  | leaf(placed :: List<batch.Placement>, dropped :: List<String>)
end

fun minute-free(option :: batch.Placement, selected :: List<batch.Placement>) -> Boolean:
  range(option.start, option.stop).all(lam(minute):
    not(selected.any(lam(item :: batch.Placement):
      (item.start <= minute) and (minute < item.stop)
    end))
  end)
end

fun concat-leaves(first :: List<Leaf>, second :: List<Leaf>) -> List<Leaf>:
  cases (List) first:
    | empty => second
    | link(item, rest) => link(item, concat-leaves(rest, second))
  end
end

fun enumerate(pending :: List<batch.Choices>, partial :: Leaf) -> List<Leaf>:
  cases (List) pending:
    | empty => [list: leaf(partial.placed.reverse(), partial.dropped.reverse())]
    | link(choice, rest) =>
      slots = choice.options.foldl(lam(slot :: batch.Placement, found :: List<Leaf>):
        if minute-free(slot, partial.placed):
          concat-leaves(found, enumerate(rest, leaf(link(slot, partial.placed), partial.dropped)))
        else: found
        end
      end, empty)
      concat-leaves(slots, enumerate(rest, leaf(partial.placed, link(choice.id, partial.dropped))))
  end
end

fun ref-count(tier :: Number, selected :: List<batch.Placement>, jobs :: List<policy.PolicyRequest>) -> Number:
  selected.foldl(lam(slot :: batch.Placement, total :: Number):
    if jobs.any(lam(job :: policy.PolicyRequest):
        (job.base.base.base.id == slot.request-id) and (job.tier == tier)
      end): total + 1
    else: total
    end
  end, 0)
end

fun ref-score(value :: Leaf, jobs :: List<policy.PolicyRequest>) -> List<Number>:
  changed = jobs.foldl(lam(job :: policy.PolicyRequest, acc :: Number):
    cases (Option) job.previous:
      | none => acc
      | some(prior) =>
        if value.placed.member(prior): acc else: acc - 1 end
    end
  end, 0)
  shift = jobs.foldl(lam(job :: policy.PolicyRequest, acc :: Number):
    value.placed.foldl(lam(slot :: batch.Placement, total :: Number):
      if slot.request-id == job.base.base.base.id:
        total - num-abs(slot.start - job.base.base.base.need.preferred)
      else: total
      end
    end, acc)
  end, 0)
  [list: ref-count(3, value.placed, jobs), ref-count(2, value.placed, jobs),
    ref-count(1, value.placed, jobs), ref-count(0, value.placed, jobs), changed, shift]
end

fun lex-better(a :: List<Number>, b :: List<Number>) -> Boolean:
  cases (List) a:
    | empty => false
    | link(x, tail-a) =>
      cases (List) b:
        | empty => false
        | link(y, tail-b) =>
          if x == y: lex-better(tail-a, tail-b)
          else: x > y
          end
      end
  end
end

fun reference(jobs :: List<policy.PolicyRequest>) -> batch.Plan:
  choices = batch.ordered-choices(jobs.map(lam(job :: policy.PolicyRequest): job.base.base.base end), catalog)
  leaves = enumerate(choices, leaf(empty, empty))
  best = leaves.foldl(lam(candidate :: Leaf, incumbent :: Leaf):
    if lex-better(ref-score(candidate, jobs), ref-score(incumbent, jobs)): candidate
    else: incumbent
    end
  end, leaf(empty, jobs.map(lam(job :: policy.PolicyRequest): job.base.base.base.id end)))
  vector = ref-score(best, jobs)
  cases (List) vector.reverse():
    | empty => batch.search-limit
    | link(neg-shift, _) => batch.solved(best.placed, best.dropped, 0 - neg-shift)
  end
end

fun control(tier-a :: Number, tier-b :: Number, last :: Number) -> Boolean:
  jobs = [list: make-job("A", 0, 3, 1, 0, tier-a, some(batch.scheduled("A", "Alpha", 1, 2))),
    make-job("B", 0, 3, 2, 1, tier-b, none), make-job("C", 0, 3, 1, last, 1, none)]
  result = report(jobs, 10000)
  plan-of(result) == reference(jobs)
end

check "48 native bounded search controls agree with exhaustive independent leaves":
  range(0, 4).all(lam(a):
    range(0, 4).all(lam(b):
      range(0, 3).all(lam(c): control(a, b, c) end)
    end)
  end) is true
end


# Scenario planning uses a single shared assignment, not one optimization
# per possible disruption, and each scenario has its own capacity ledger.
fun robust-result(jobs :: List<policy.PolicyRequest>, scenarios :: List<robust.Scenario>,
    fuel :: Number) -> robust.RobustReport:
  robust.plan-robust(jobs, catalog, empty, pools, empty, scenarios, fuel)
end

check "individually feasible placements can have no robust common placement":
  one = make-job("A", 0, 2, 1, 0, 3, none)
  early = robust.scenario("early", [list: robust.room-closure("Alpha", repair.span(0, 1))], empty, empty)
  late = robust.scenario("late", [list: robust.room-closure("Alpha", repair.span(1, 2))], empty, empty)
  plan-of(robust-result([list: one], [list: early], 100).result) is
    batch.solved([list: batch.scheduled("A", "Alpha", 1, 2)], empty, 1)
  plan-of(robust-result([list: one], [list: late], 100).result) is
    batch.solved([list: batch.scheduled("A", "Alpha", 0, 1)], empty, 0)
  both = robust-result([list: one], [list: early, late], 100)
  both.scenario-ids is [list: "early", "late"]
  plan-of(both.result) is batch.solved(empty, [list: "A"], 0)
  robust-result([list: one], [list: late, early], 100) is both
  robust.check-robust(plan-of(both.result), score-of(both.result), [list: one],
    catalog, empty, pools, empty, [list: early, late]) is verify.feasible(0, 0)
  optimistic-plan = batch.solved([list: batch.scheduled("A", "Alpha", 0, 1)], empty, 0)
  cases (verify.Verification) robust.check-robust(optimistic-plan,
      policy.score(policy.counts(1, 0, 0, 0), 0, 0), [list: one],
      catalog, empty, pools, empty, [list: early, late]):
    | failed(_) => true
    | feasible(_, _) => false
  end is true
end

check "touching closures and capacity holds leave the common middle slot":
  one = make-job("A", 0, 3, 1, 0, 2, some(batch.scheduled("A", "Alpha", 1, 2)))
  first = robust.scenario("first", [list: robust.room-closure("Alpha", repair.span(0, 1))],
    empty, [list: capacity.held("a", "kit", repair.span(0, 1), 1)])
  second = robust.scenario("second", [list: robust.room-closure("Alpha", repair.span(2, 3))],
    empty, [list: capacity.held("b", "kit", repair.span(2, 3), 1)])
  result = robust-result([list: one], [list: first, second], 100)
  plan-of(result.result) is batch.solved([list: batch.scheduled("A", "Alpha", 1, 2)], empty, 1)
  score-of(result.result) is policy.score(policy.counts(0, 1, 0, 0), 0, 1)
  robust.check-robust(plan-of(result.result), score-of(result.result), [list: one],
    catalog, empty, pools, empty, [list: first, second]) is verify.feasible(1, 1)
  plan-of(robust-result([list: one], [list: first, second], 1).result) is batch.search-limit
end

check "scenario-local capacity may not be added across mutually exclusive worlds":
  a = make-job("A", 0, 1, 1, 0, 3, none)
  b = make-job("B", 0, 1, 1, 0, 0, none)
  venues = [list: rooms.venue("Alpha", 20, empty, empty), rooms.venue("Beta", 20, empty, empty)]
  two-units = [list: capacity.pool("kit", 2)]
  left = robust.scenario("left", empty, empty, [list: capacity.held("left", "kit", repair.span(0, 1), 1)])
  right = robust.scenario("right", empty, empty, [list: capacity.held("right", "kit", repair.span(0, 1), 1)])
  result = robust.plan-robust([list: a, b], venues, empty, two-units, empty, [list: left, right], 1000)
  plan-of(result.result) is batch.solved([list: batch.scheduled("A", "Alpha", 0, 1)], [list: "B"], 0)
  robust.check-robust(plan-of(result.result), score-of(result.result), [list: a, b],
    venues, empty, two-units, empty, [list: left, right]) is verify.feasible(1, 0)
end

check "fixed exclusive resource holds also restrict common placements":
  mic = policy.policy-request(capacity.pool-request(batch.resource-request(batch.request("Mic",
    rooms.meeting(repair.span(0, 1), 1, 0, 1, empty)), [list: "mic"]), empty), 3, none)
  blocked = robust.scenario("blocked", empty, [list: batch.resource-booking("mic", repair.span(0, 1))], empty)
  free = robust.scenario("free", empty, empty, empty)
  result = robust-result([list: mic], [list: free, blocked], 100)
  plan-of(result.result) is batch.solved(empty, [list: "Mic"], 0)
end

check "reject invalid scenario catalogs before any plan can be certified":
  none-scenes = robust-result(empty, empty, 100)
  plan-of(none-scenes.result) is batch.invalid-batch("robust planning requires 1..8 scenarios")
  first = robust.scenario("X", empty, empty, empty)
  plan-of(robust-result(empty, [list: first, first], 100).result) is
    batch.invalid-batch("duplicate scenario ID: X")
  missing = robust.scenario("bad", [list: robust.room-closure("Missing", repair.span(0, 1))], empty, empty)
  plan-of(robust-result(empty, [list: first, missing], 100).result) is
    batch.invalid-batch("bad: unknown closure room: Missing")
  blank = robust.scenario(" ", empty, empty, empty)
  plan-of(robust-result(empty, [list: blank], 100).result) is
    batch.invalid-batch("scenario ID must not be blank")
  invalid-hold = robust.scenario("over", empty, empty, [list: capacity.held("over", "kit", repair.span(0, 1), 2)])
  cases (policy.PolicyReport) robust-result(empty, [list: first, invalid-hold], 100).result:
    | policy-rejected(_) => true
    | else => false
  end is true
end

# Independent bounded oracle: enumerate literal candidate starts from request
# windows and use integer-minute occupancy, not scenario materialization,
# production alternatives, conflict predicates, or branch-and-bound scores.
fun minutely-allowed(slot :: batch.Placement, selected :: List<batch.Placement>,
    first :: Number, second :: Number) -> Boolean:
  range(slot.start, slot.stop).all(lam(minute):
    (minute <> first) and (minute <> second) and
      not(selected.any(lam(item :: batch.Placement):
        (item.start <= minute) and (minute < item.stop)
      end))
  end)
end

fun literal-choices(jobs :: List<policy.PolicyRequest>) -> List<batch.Choices>:
  jobs.map(lam(job :: policy.PolicyRequest):
    request = job.base.base.base
    need = request.need
    options = range(need.window.start, (need.window.stop - need.duration) + 1).map(lam(start):
      batch.scheduled(request.id, "Alpha", start, start + need.duration)
    end)
    batch.choices(request.id, need.preferred, options)
  end)
end

fun enumerate-common(pending :: List<batch.Choices>, partial :: Leaf,
    first :: Number, second :: Number) -> List<Leaf>:
  cases (List) pending:
    | empty => [list: leaf(partial.placed.reverse(), partial.dropped.reverse())]
    | link(choice, rest) =>
      placed = choice.options.foldl(lam(slot :: batch.Placement, found :: List<Leaf>):
        if minutely-allowed(slot, partial.placed, first, second):
          concat-leaves(found, enumerate-common(rest, leaf(link(slot, partial.placed), partial.dropped), first, second))
        else: found
        end
      end, empty)
      concat-leaves(placed, enumerate-common(rest, leaf(partial.placed, link(choice.id, partial.dropped)), first, second))
  end
end

fun robust-control(first :: Number, second :: Number, tier :: Number) -> Boolean:
  jobs = [list: make-job("A", 0, 4, 1, 0, tier, some(batch.scheduled("A", "Alpha", 2, 3))),
    make-job("B", 0, 4, 1, 1, 2, none), make-job("C", 0, 4, 2, 0, 1, none)]
  s1 = robust.scenario("room", [list: robust.room-closure("Alpha", repair.span(first, first + 1))], empty, empty)
  s2 = robust.scenario("pool", empty, empty, [list: capacity.held("held", "kit", repair.span(second, second + 1), 1)])
  s3 = robust.scenario("unchanged", empty, empty, empty)
  worlds = [list: s1, s2, s3]
  leaves = enumerate-common(literal-choices(jobs), leaf(empty, empty), first, second)
  best = leaves.foldl(lam(candidate :: Leaf, incumbent :: Leaf):
    if lex-better(ref-score(candidate, jobs), ref-score(incumbent, jobs)): candidate
    else: incumbent
    end
  end, leaf(empty, jobs.map(lam(job :: policy.PolicyRequest): job.base.base.base.id end)))
  value = robust-result(jobs, worlds, 10000)
  cases (batch.Plan) plan-of(value.result):
    | solved(placed, dropped, shift) =>
      (ref-score(leaf(placed, dropped), jobs) == ref-score(best, jobs)) and
        (robust.check-robust(plan-of(value.result), score-of(value.result), jobs,
          catalog, empty, pools, empty, worlds) == verify.feasible(placed.length(), shift)) and
        (robust-result(jobs, worlds.reverse(), 10000) == value)
    | else => false
  end
end

check "32 independent exhaustive three-scenario controls":
  range(0, 4).all(lam(first):
    range(0, 4).all(lam(second):
      [list: 0, 3].all(lam(tier): robust-control(first, second, tier) end)
    end)
  end) is true
end

check "conditional recourse recovers distinct scenario-local schedules with one budget":
  one = make-job("A", 0, 2, 1, 0, 3, none)
  early = robust.scenario("early", [list: robust.room-closure("Alpha", repair.span(0, 1))], empty, empty)
  late = robust.scenario("late", [list: robust.room-closure("Alpha", repair.span(1, 2))], empty, empty)
  worlds = [list: early, late]
  value = robust.plan-recourse([list: one], catalog, empty, pools, empty, worlds, 1000)
  robust.check-recourse(value, [list: one], catalog, empty, pools, empty, worlds, 1000) is true
  robust.plan-recourse([list: one], catalog, empty, pools, empty, worlds.reverse(), 1000) is value
  cases (robust.RecourseReport) value:
    | recourse-certified(common, objective, effort, reports, worst, maximum, used) =>
      (common == batch.solved(empty, [list: "A"], 0)) and
        (objective == policy.score(policy.counts(0, 0, 0, 0), 0, 0)) and
        (reports.map(lam(w :: robust.WorldResult): w.id end) == [list: "early", "late"]) and
        (reports.map(lam(w :: robust.WorldResult): w.plan end) == [list:
          batch.solved([list: batch.scheduled("A", "Alpha", 1, 2)], empty, 1),
          batch.solved([list: batch.scheduled("A", "Alpha", 0, 1)], empty, 0)]) and
        (reports.all(lam(w :: robust.WorldResult): w.changes == robust.churn(0, 0, 1) end)) and
        (worst == policy.score(policy.counts(1, 0, 0, 0), 0, 1)) and (maximum == 1) and
        (used == (effort.visited + reports.foldl(lam(w :: robust.WorldResult, sum :: Number):
          sum + w.effort.visited end, 0))) and (used <= 1000)
    | else => false
  end is true
  cases (robust.RecourseReport) value:
    | recourse-certified(_, _, _, _, _, _, used) =>
      cases (robust.RecourseReport) robust.plan-recourse([list: one], catalog, empty, pools,
          empty, worlds, used - 1):
        | recourse-unproved(actual) => actual == (used - 1)
        | else => false
      end
    | else => false
  end is true
  cases (robust.RecourseReport) value:
    | recourse-certified(common, objective, effort, reports, worst, maximum, used) =>
      altered = robust.recourse-certified(common, objective, effort, reports, worst, maximum + 1, used)
      not(robust.check-recourse(altered, [list: one], catalog, empty, pools, empty, worlds, 1000))
    | else => false
  end is true
  cases (robust.RecourseReport) value:
    | recourse-certified(common, objective, effort, reports, worst, maximum, used) =>
      altered = robust.recourse-certified(common, objective, effort, reports.reverse(), worst, maximum, used)
      not(robust.check-recourse(altered, [list: one], catalog, empty, pools, empty, worlds, 1000))
    | else => false
  end is true
  robust.check-recourse(value, [list: one], catalog, empty, pools, empty, [list: early], 1000) is false
end

check "explicit recourse churn distinguishes moved, removed, and added requests":
  old-a = batch.scheduled("A", "Alpha", 0, 1)
  new-a = batch.scheduled("A", "Alpha", 1, 2)
  old-b = batch.scheduled("B", "Alpha", 2, 3)
  new-c = batch.scheduled("C", "Alpha", 3, 4)
  robust.count-churn([list: old-a, old-b], [list: new-a, new-c]) is robust.churn(1, 1, 1)
  robust.count-churn([list: old-a, old-b], [list: old-b, old-a]) is robust.churn(0, 0, 0)
  robust.count-churn(empty, [list: new-c]) is robust.churn(0, 0, 1)
  robust.count-churn([list: old-b], empty) is robust.churn(0, 1, 0)
end

check "shared feasible prior is retained and replay rejects a false effort aggregate":
  prior = batch.scheduled("A", "Alpha", 1, 2)
  a = make-job("A", 0, 3, 1, 0, 2, some(prior))
  first = robust.scenario("first", [list: robust.room-closure("Alpha", repair.span(0, 1))], empty, empty)
  second = robust.scenario("second", [list: robust.room-closure("Alpha", repair.span(2, 3))], empty, empty)
  worlds = [list: first, second]
  value = robust.plan-recourse([list: a], catalog, empty, pools, empty, worlds, 1000)
  cases (robust.RecourseReport) value:
    | recourse-certified(common, objective, effort, reports, worst, maximum, used) =>
      (common == batch.solved([list: prior], empty, 1)) and
      reports.all(lam(w :: robust.WorldResult): (w.plan == common) and (w.changes == robust.churn(0, 0, 0)) end) and
      (maximum == 0) and
      not(robust.check-recourse(robust.recourse-certified(common, objective, effort, reports,
        worst, maximum, used + 1), [list: a], catalog, empty, pools, empty, worlds, 1000))
    | else => false
  end is true
  robust.check-recourse(value, [list: a], catalog, empty, pools, empty, worlds, 1000) is true
end

# Independent conditional frontier: every literal minute placement or skip is
# enumerated, then the complete-leaf score is compared with the native result.
fun reference-priors(jobs :: List<policy.PolicyRequest>, common :: List<batch.Placement>)
    -> List<policy.PolicyRequest>:
  jobs.map(lam(job :: policy.PolicyRequest):
    prior = cases (List) common.filter(lam(slot :: batch.Placement):
        slot.request-id == job.base.base.base.id end):
      | empty => none
      | link(slot, _) => some(slot)
    end
    policy.policy-request(job.base, job.tier, prior)
  end)
end

fun reference-world(jobs :: List<policy.PolicyRequest>, blocked :: Number,
    result :: robust.WorldResult) -> Boolean:
  leaves = enumerate-common(literal-choices(jobs), leaf(empty, empty), blocked, -1)
  best = leaves.foldl(lam(candidate :: Leaf, incumbent :: Leaf):
    if lex-better(ref-score(candidate, jobs), ref-score(incumbent, jobs)): candidate
    else: incumbent
    end
  end, leaf(empty, jobs.map(lam(job :: policy.PolicyRequest): job.base.base.base.id end)))
  cases (batch.Plan) result.plan:
    | solved(placed, dropped, _) => ref-score(leaf(placed, dropped), jobs) == ref-score(best, jobs)
    | else => false
  end
end

fun recourse-control(first :: Number, second :: Number) -> Boolean:
  jobs = [list: make-job("A", 0, 4, 1, 0, 3, none),
    make-job("B", 0, 4, 2, 1, 2, none), make-job("C", 0, 4, 1, 2, 1, none)]
  s1 = robust.scenario("a", [list: robust.room-closure("Alpha", repair.span(first, first + 1))], empty, empty)
  s2 = robust.scenario("b", [list: robust.room-closure("Alpha", repair.span(second, second + 1))], empty, empty)
  worlds = [list: s1, s2]
  value = robust.plan-recourse(jobs, catalog, empty, pools, empty, worlds, 10000)
  cases (robust.RecourseReport) value:
    | recourse-certified(common, _, _, reports, _, _, _) =>
      cases (batch.Plan) common:
        | solved(slots, _, _) =>
          local-jobs = reference-priors(jobs, slots)
          reports.all(lam(w :: robust.WorldResult):
            reference-world(local-jobs, if w.id == "a": first else: second end, w)
          end) and robust.check-recourse(value, jobs, catalog, empty, pools, empty, worlds, 10000)
        | else => false
      end
    | else => false
  end
end

check "16 native independent conditional recourse controls":
  range(0, 4).all(lam(first):
    range(0, 4).all(lam(second): recourse-control(first, second) end)
  end) is true
end

# M1 common-optimum cohort. The literal oracle already enumerates every
# complete feasible leaf without the native branch score or bound.
fun literal-tied-plans(jobs :: List<policy.PolicyRequest>) -> List<batch.Plan>:
  choices = batch.ordered-choices(jobs.map(lam(job :: policy.PolicyRequest): job.base.base.base end), catalog)
  leaves = enumerate(choices, leaf(empty, empty))
  best-vector = leaves.foldl(lam(candidate :: Leaf, incumbent :: List<Number>):
    vector = ref-score(candidate, jobs)
    if lex-better(vector, incumbent): vector else: incumbent end
  end, [list: -1, 0, 0, 0, 0, 0])
  cohort = leaves.filter(lam(candidate :: Leaf): ref-score(candidate, jobs) == best-vector end)
  cohort.map(lam(candidate :: Leaf):
    cases (List) best-vector.reverse():
      | empty => batch.search-limit
      | link(neg-shift, _) => batch.solved(candidate.placed, candidate.dropped, 0 - neg-shift)
    end
  end)
end

fun tied-common(jobs :: List<policy.PolicyRequest>, scenarios :: List<robust.Scenario>,
    fuel :: Number) -> robust.RobustTiesReport:
  robust.plan-robust-ties(jobs, catalog, empty, pools, empty, scenarios, fuel)
end

fun all-cohort-controls(tier-a :: Number, tier-b :: Number, last :: Number) -> Boolean:
  jobs = [list: make-job("A", 0, 3, 1, 0, tier-a, some(batch.scheduled("A", "Alpha", 1, 2))),
    make-job("B", 0, 3, 2, 1, tier-b, none), make-job("C", 0, 3, 1, last, 1, none)]
  scenarios = [list: robust.scenario("base", empty, empty, empty)]
  expected = literal-tied-plans(jobs)
  cases (policy.TiesReport) tied-common(jobs, scenarios, 10000).result:
    | ties-certified(plans, objective, effort) =>
      (plans == expected) and (effort.visited > 0) and
      plans.all(lam(plan :: batch.Plan):
        cases (verify.Verification) robust.check-robust(plan, objective, jobs, catalog,
            empty, pools, empty, scenarios):
          | feasible(_, _) => true
          | failed(_) => false
        end
      end)
    | else => false
  end
end

check "common optimum cohort agrees with 48 exhaustive literal controls":
  range(0, 4).all(lam(a):
    range(0, 4).all(lam(b):
      range(0, 3).all(lam(c): all-cohort-controls(a, b, c) end)
    end)
  end) is true
end

check "two mutually exclusive common rooms/time choices preserve both canonical ties":
  a = make-job("A", 0, 3, 1, 1, 2, none)
  b = make-job("B", 0, 3, 1, 1, 2, none)
  early = robust.scenario("early", [list: robust.room-closure("Alpha", repair.span(0, 1))], empty, empty)
  late = robust.scenario("late", [list: robust.room-closure("Alpha", repair.span(2, 3))], empty, empty)
  jobs = [list: b, a]
  worlds = [list: late, early]
  result = tied-common(jobs, worlds, 1000)
  expected = [list:
    batch.solved([list: batch.scheduled("A", "Alpha", 1, 2)], [list: "B"], 0),
    batch.solved([list: batch.scheduled("B", "Alpha", 1, 2)], [list: "A"], 0)]
  cases (policy.TiesReport) result.result:
    | ties-certified(plans, score, _) =>
      (result.scenario-ids == [list: "early", "late"]) and
      (plans == expected) and (score == policy.score(policy.counts(0, 1, 0, 0), 0, 0)) and
      (tied-common([list: a, b], [list: early, late], 1000) == result) and
      (plan-of(robust-result(jobs, worlds, 1000).result) ==
        batch.solved([list: batch.scheduled("A", "Alpha", 1, 2)], [list: "B"], 0))
    | else => false
  end is true
end

check "cohort exhausts atomically on a one-state-short budget":
  a = make-job("A", 0, 1, 1, 0, 2, none)
  b = make-job("B", 0, 1, 1, 0, 2, none)
  jobs = [list: a, b]
  worlds = [list: robust.scenario("base", empty, empty, empty)]
  full = tied-common(jobs, worlds, 1000)
  cases (policy.TiesReport) full.result:
    | ties-certified(plans, _, effort) =>
      exact = tied-common(jobs, worlds, effort.visited)
      short = tied-common(jobs, worlds, effort.visited - 1)
      (plans.length() == 2) and (exact == full) and
      (cases (policy.TiesReport) short.result:
        | ties-unproved(spent) => spent.visited == (effort.visited - 1)
        | else => false
      end)
    | else => false
  end is true
end

check "invalid cohort inputs and the empty feasible schedule":
  cases (policy.TiesReport) tied-common(empty, empty, 10).result:
    | ties-rejected(_) => true
    | else => false
  end is true
  cases (policy.TiesReport) tied-common(empty, [list: robust.scenario("base", empty, empty, empty)], 10).result:
    | ties-certified(plans, objective, effort) =>
      (plans == [list: batch.solved(empty, empty, 0)]) and
      (objective == policy.score(policy.counts(0, 0, 0, 0), 0, 0)) and (effort.visited == 1)
    | else => false
  end is true
end

fun joint-job(id :: String, start :: Number, stop :: Number, preferred :: Number,
    tier :: Number, features :: List<String>) -> policy.PolicyRequest:
  policy.policy-request(capacity.pool-request(batch.resource-request(batch.request(id,
    rooms.meeting(repair.span(start, stop), 1, preferred, 1, features)), empty),
    empty), tier, none)
end

joint-catalog = [list: rooms.venue("Alpha", 20, [list: "A-only"], empty),
  rooms.venue("Beta", 20, [list: "B-only"], empty)]
joint-jobs = [list:
  joint-job("J0", 2, 3, 2, 1, [list: "B-only"]),
  joint-job("J1", 0, 2, 1, 0, [list: "A-only"]),
  joint-job("J2", 1, 3, 1, 1, empty),
  joint-job("J3", 1, 2, 1, 0, [list: "A-only"])]
joint-worlds = [list:
  robust.scenario("base-a", empty, empty, empty),
  robust.scenario("closed", [list: robust.room-closure("Alpha", repair.span(0, 1)),
    robust.room-closure("Beta", repair.span(0, 1))], empty, empty),
  robust.scenario("base-b", empty, empty, empty)]
joint-expected = batch.solved([list:
  batch.scheduled("J0", "Beta", 2, 3),
  batch.scheduled("J2", "Beta", 1, 2),
  batch.scheduled("J3", "Alpha", 1, 2)], [list: "J1"], 0)

fun joint-result(limit :: Number) -> robust.JointReport:
  robust.plan-joint-recourse(joint-jobs, joint-catalog, empty, empty, empty, joint-worlds, limit)
end

check "joint common optimum picks a different tied baseline and halves recourse churn":
  initial = robust.plan-recourse(joint-jobs, joint-catalog, empty, empty, empty, joint-worlds, 10000)
  result = joint-result(10000)
  cases (robust.RecourseReport) initial:
    | recourse-certified(old, old-score, _, _, old-worst, old-max, _) =>
      cases (robust.JointReport) result:
        | joint-certified(score, effort, selected, evaluated, used) =>
          (old <> selected.common) and (selected.common == joint-expected) and
          (score == old-score) and (selected.worst == old-worst) and
          (old-max == 2) and (selected.max-churn == 1) and
          (evaluated.length() == 2) and
          (used == (effort.visited + evaluated.foldl(lam(item :: robust.JointSummary, count :: Number):
            count + item.visited
          end, 0))) and
          (robust.plan-joint-recourse(joint-jobs.reverse(), joint-catalog, empty, empty,
            empty, joint-worlds.reverse(), 10000) == result)
        | else => false
      end
    | else => false
  end is true
end

check "joint search refuses the entire campaign if any tied baseline cannot be completed":
  full = joint-result(10000)
  cases (robust.JointReport) full:
    | joint-certified(_, _, _, _, used) =>
      (joint-result(used) == full) and
      (joint-result(used - 1) == robust.joint-unproved(used - 1))
    | else => false
  end is true
end

check "selected joint world decisions independently verify against their own constraints":
  cases (robust.JointReport) joint-result(10000):
    | joint-certified(score, _, selected, _, _) =>
      cases (batch.Plan) selected.common:
        | solved(slots, _, _) =>
          (robust.check-robust(selected.common, score, joint-jobs, joint-catalog,
              empty, empty, empty, joint-worlds) == verify.feasible(3, 0)) and
          selected.worlds.all(lam(world :: robust.WorldResult):
            scenarios = joint-worlds.filter(lam(item :: robust.Scenario): item.id == world.id end)
            cases (verify.Verification) robust.check-robust(world.plan, world.objective,
                robust.rebase-priors(joint-jobs, slots), joint-catalog, empty, empty, empty, scenarios):
              | feasible(_, _) => true
              | failed(_) => false
            end
          end)
        | else => false
      end
    | else => false
  end is true
end

# A world-level tie can hide different total churn even when the old-prior
# movement penalty and shift are identical. Use the actual native room
# options, not a hand-authored list of candidate reports.
fun duration-job(id :: String, start :: Number, stop :: Number, duration :: Number,
    preferred :: Number, tier :: Number, features :: List<String>) -> policy.PolicyRequest:
  policy.policy-request(capacity.pool-request(batch.resource-request(batch.request(id,
    rooms.meeting(repair.span(start, stop), duration, preferred, 1, features)), empty),
    empty), tier, none)
end

check "world score ties minimize actual churn rather than the first traversal leaf":
  jobs = [list:
    duration-job("A", 0, 4, 4, 0, 2, empty),
    duration-job("B", 2, 4, 2, 2, 0, empty),
    duration-job("C", 1, 2, 1, 1, 1, empty),
    duration-job("D", 3, 4, 1, 3, 0, [list: "A-only"])]
  baseline = [list: batch.scheduled("C", "Beta", 1, 2), batch.scheduled("D", "Alpha", 3, 4)]
  world-jobs = robust.rebase-priors(jobs, baseline)
  worlds = [list: robust.scenario("open", empty, empty, empty)]
  result = robust.plan-robust-ties(world-jobs, joint-catalog, empty, empty, empty, worlds, 10000)
  cases (policy.TiesReport) result.result:
    | ties-certified(plans, objective, effort) =>
      cases (Option) robust.best-world-tie(plans, baseline, objective, "open", effort):
        | none => false
        | some(selected) =>
          (selected.objective == policy.score(policy.counts(0, 1, 1, 1), 1, 0)) and
          (robust.churn-total(selected.changes) == 2) and
          (selected.plan == batch.solved([list:
            batch.scheduled("A", "Beta", 0, 4),
            batch.scheduled("C", "Alpha", 1, 2),
            batch.scheduled("D", "Alpha", 3, 4)], [list: "B"], 0)) and
          (plan-of(robust.plan-robust(world-jobs, joint-catalog,
            empty, empty, empty, worlds, 10000).result) ==
            batch.solved([list: batch.scheduled("A", "Alpha", 0, 4),
              batch.scheduled("B", "Beta", 2, 4),
              batch.scheduled("C", "Beta", 1, 2)], [list: "D"], 0))
      end
    | else => false
  end is true
end

check "joint result independently checks common plans and selected world witnesses":
  value = joint-result(10000)
  robust.check-joint(value, joint-jobs, joint-catalog, empty, empty, empty, joint-worlds, 10000) is true
end

check "joint accounting rejects an altered selected churn and incomplete summary cohort":
  cases (robust.JointReport) joint-result(10000):
    | joint-certified(score, effort, selected, evaluated, used) =>
      bad = robust.joint-candidate(selected.common, selected.worlds, selected.worst,
        selected.max-churn + 1)
      (not(robust.check-joint(robust.joint-certified(score, effort, bad, evaluated, used),
        joint-jobs, joint-catalog, empty, empty, empty, joint-worlds, 10000))) and
        (not(robust.check-joint(robust.joint-certified(score, effort, selected, empty, used),
          joint-jobs, joint-catalog, empty, empty, empty, joint-worlds, 10000)))
    | else => false
  end is true
end
