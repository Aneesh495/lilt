import file("../src/priority.arr") as policy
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
