provide *
provide-types *

import file("batch.arr") as batch
import file("capacity.arr") as capacity
import file("capacity-verify.arr") as independent
import file("rooms.arr") as rooms
import file("repair.arr") as repair
import file("verify.arr") as verify

# This is a separate explicit policy. Existing count/shift solvers retain
# their semantics. A priority is an abstract, caller-declared request tier.
data PolicyRequest:
  | policy-request(base :: capacity.PoolRequest, tier :: Number,
      previous :: Option<batch.Placement>)
end

data Counts:
  | counts(tier3 :: Number, tier2 :: Number, tier1 :: Number, tier0 :: Number)
end

data Score:
  | score(selected :: Counts, changed :: Number, shift :: Number)
end

data PolicyReport:
  | policy-certified(plan :: batch.Plan, objective :: Score, effort :: batch.SearchEffort)
  | policy-unproved(effort :: batch.SearchEffort)
  | policy-rejected(reason :: String)
end

data Preference:
  | preference(tier :: Number, previous :: Option<batch.Placement>)
end

data PolicyChoice:
  | policy-choice(choice :: batch.Choices, pref :: Preference)
end

data Branch:
  | branch(placed :: List<batch.Placement>, dropped :: List<String>, objective :: Score)
end

data Visit:
  | visited(incumbent :: Branch, fuel :: Number, pruned :: Number)
  | exhausted(pruned :: Number)
end

fun policy-error(jobs :: List<PolicyRequest>) -> Option<String>:
  cases (List) jobs:
    | empty => none
    | link(job, rest) =>
      id = job.base.base.base.id
      if not(num-is-integer(job.tier)) or (job.tier < 0) or (job.tier > 3):
        some("priority tier must be 0..3: " + id)
      else:
        cases (Option) job.previous:
          | none => policy-error(rest)
          | some(prior) =>
            if (prior.request-id <> id) or (string-length(prior.room-id) == 0) or
                not(repair.valid-span(repair.span(prior.start, prior.stop))):
              some("invalid prior placement: " + id)
            else: policy-error(rest)
            end
        end
      end
  end
end

fun priority-for(id :: String, jobs :: List<PolicyRequest>) -> Preference:
  cases (List) jobs:
    | empty => preference(0, none)
    | link(job, rest) =>
      if job.base.base.base.id == id: preference(job.tier, job.previous)
      else: priority-for(id, rest)
      end
  end
end

fun increment(tier :: Number, totals :: Counts) -> Counts:
  if tier == 3: counts(totals.tier3 + 1, totals.tier2, totals.tier1, totals.tier0)
  else if tier == 2: counts(totals.tier3, totals.tier2 + 1, totals.tier1, totals.tier0)
  else if tier == 1: counts(totals.tier3, totals.tier2, totals.tier1 + 1, totals.tier0)
  else: counts(totals.tier3, totals.tier2, totals.tier1, totals.tier0 + 1)
  end
end

fun compare-counts(a :: Counts, b :: Counts) -> Number:
  if a.tier3 <> b.tier3: a.tier3 - b.tier3
  else if a.tier2 <> b.tier2: a.tier2 - b.tier2
  else if a.tier1 <> b.tier1: a.tier1 - b.tier1
  else: a.tier0 - b.tier0
  end
end

fun better(a :: Score, b :: Score) -> Boolean:
  comparison = compare-counts(a.selected, b.selected)
  (comparison > 0) or ((comparison == 0) and
    ((a.changed < b.changed) or ((a.changed == b.changed) and (a.shift < b.shift))))
end

fun movement(prior :: Option<batch.Placement>, next :: Option<batch.Placement>) -> Number:
  cases (Option) prior:
    | none => 0
    | some(old) =>
      cases (Option) next:
        | none => 1
        | some(current) => if current == old: 0 else: 1 end
      end
  end
end

fun choose(job :: PolicyChoice, slot :: batch.Placement, current :: Branch) -> Branch:
  old = current.objective
  branch(link(slot, current.placed), current.dropped,
    score(increment(job.pref.tier, old.selected),
      old.changed + movement(job.pref.previous, some(slot)),
      old.shift + num-abs(slot.start - job.choice.preferred)))
end

fun omit(job :: PolicyChoice, current :: Branch) -> Branch:
  old = current.objective
  branch(current.placed, link(job.choice.id, current.dropped),
    score(old.selected, old.changed + movement(job.pref.previous, none), old.shift))
end

# Every remaining nonempty choice is optimistically selected. Increased
# counts are lexicographically optimistic; movement and shift never decrease.
# Equality can be pruned because canonical DFS has already visited its
# incumbent and subsequent equal-score leaves cannot win the original ID order.
fun optimistic(pending :: List<PolicyChoice>, selected :: Counts) -> Counts:
  pending.foldl(lam(job :: PolicyChoice, total :: Counts):
    if is-empty(job.choice.options): total
    else: increment(job.pref.tier, total)
    end
  end, selected)
end

fun cannot-improve(pending :: List<PolicyChoice>, current :: Score, best :: Score) -> Boolean:
  comparison = compare-counts(optimistic(pending, current.selected), best.selected)
  (comparison < 0) or ((comparison == 0) and
    ((current.changed > best.changed) or ((current.changed == best.changed) and (current.shift >= best.shift))))
end

fun visit(pending :: List<PolicyChoice>, current :: Branch, incoming :: Visit,
    conflicts :: batch.Conflict) -> Visit:
  cases (Visit) incoming:
    | exhausted(_) => incoming
    | visited(best, fuel, pruned) =>
      if fuel == 0: exhausted(pruned)
      else if cannot-improve(pending, current.objective, best.objective):
        visited(best, fuel - 1, pruned + 1)
      else:
        cases (List) pending:
          | empty =>
            if better(current.objective, best.objective): visited(current, fuel - 1, pruned)
            else: visited(best, fuel - 1, pruned)
            end
          | link(job, rest) =>
            slots = visit-options(job, job.choice.options, rest, current,
              visited(best, fuel - 1, pruned), conflicts)
            visit(rest, omit(job, current), slots, conflicts)
        end
      end
  end
end

fun visit-options(job :: PolicyChoice, options :: List<batch.Placement>, rest :: List<PolicyChoice>,
    current :: Branch, incoming :: Visit, conflicts :: batch.Conflict) -> Visit:
  cases (Visit) incoming:
    | exhausted(_) => incoming
    | visited(_, _, _) =>
      cases (List) options:
        | empty => incoming
        | link(slot, later) =>
          if conflicts(slot, current.placed):
            visit-options(job, later, rest, current, incoming, conflicts)
          else:
            next = visit(rest, choose(job, slot, current), incoming, conflicts)
            visit-options(job, later, rest, current, next, conflicts)
          end
      end
  end
end

fun solve-policy(choices :: List<PolicyChoice>, limit :: Number,
    conflicts :: batch.Conflict) -> PolicyReport:
  empty-branch = branch(empty, empty, score(counts(0, 0, 0, 0), 0, 0))
  missing = branch(empty, empty, score(counts(-1, 0, 0, 0), 0, 0))
  cases (Visit) visit(choices, empty-branch, visited(missing, limit, 0), conflicts):
    | exhausted(pruned) => policy-unproved(batch.search-effort(limit, pruned))
    | visited(best, remaining, pruned) =>
      policy-certified(batch.solved(best.placed.reverse(), best.dropped.reverse(),
        best.objective.shift), best.objective, batch.search-effort(limit - remaining, pruned))
  end
end

fun plan-policy(jobs :: List<PolicyRequest>, catalog :: List<rooms.Room>,
    exclusive-bookings :: List<batch.ResourceBooking>, pools :: List<capacity.Pool>,
    held :: List<capacity.Held>, limit :: Number) -> PolicyReport:
  pooled-jobs = jobs.map(lam(job :: PolicyRequest): job.base end)
  cases (Option) policy-error(jobs):
    | some(reason) => policy-rejected(reason)
    | none =>
      cases (Option) capacity.invalid-pools(pooled-jobs, pools, held):
        | some(reason) => policy-rejected(reason)
        | none =>
          base = pooled-jobs.map(lam(job :: capacity.PoolRequest): job.base end)
          pooled = capacity.pool-conflict(pooled-jobs, pools, held)
          batch.with-resources(base, catalog, exclusive-bookings, limit, "state limit", policy-rejected,
            lam(_before, options, budget, exclusive):
              available = options.map(lam(choice :: batch.Choices):
                policy-choice(batch.choices(choice.id, choice.preferred,
                  choice.options.filter(lam(slot :: batch.Placement): not(pooled(slot, empty)) end)),
                  priority-for(choice.id, jobs))
              end)
              solve-policy(available, budget, lam(slot :: batch.Placement, placed :: List<batch.Placement>):
                exclusive(slot, placed) or pooled(slot, placed)
              end)
            end)
      end
  end
end

# The original solver deliberately prunes an equality, because it needs
# only the first canonical optimum. Joint recourse needs every tied common
# optimum. Its separate mode prunes only a strictly worse optimistic score.
data TiesReport:
  | ties-certified(plans :: List<batch.Plan>, objective :: Score, effort :: batch.SearchEffort)
  | ties-unproved(effort :: batch.SearchEffort)
  | ties-rejected(reason :: String)
end

data TiesVisit:
  | ties-visited(best :: Score, reversed :: List<Branch>, fuel :: Number, pruned :: Number)
  | ties-exhausted(pruned :: Number)
end

fun cannot-match(pending :: List<PolicyChoice>, current :: Score, best :: Score) -> Boolean:
  comparison = compare-counts(optimistic(pending, current.selected), best.selected)
  (comparison < 0) or ((comparison == 0) and
    ((current.changed > best.changed) or ((current.changed == best.changed) and (current.shift > best.shift))))
end

fun visit-ties(pending :: List<PolicyChoice>, current :: Branch, incoming :: TiesVisit,
    conflicts :: batch.Conflict) -> TiesVisit:
  cases (TiesVisit) incoming:
    | ties-exhausted(_) => incoming
    | ties-visited(best, reversed, fuel, pruned) =>
      if fuel == 0: ties-exhausted(pruned)
      else if cannot-match(pending, current.objective, best):
        ties-visited(best, reversed, fuel - 1, pruned + 1)
      else:
        cases (List) pending:
          | empty =>
            if better(current.objective, best):
              ties-visited(current.objective, [list: current], fuel - 1, pruned)
            else if current.objective == best:
              ties-visited(best, link(current, reversed), fuel - 1, pruned)
            else:
              ties-visited(best, reversed, fuel - 1, pruned)
            end
          | link(job, rest) =>
            slots = visit-tied-options(job, job.choice.options, rest, current,
              ties-visited(best, reversed, fuel - 1, pruned), conflicts)
            visit-ties(rest, omit(job, current), slots, conflicts)
        end
      end
  end
end

fun visit-tied-options(job :: PolicyChoice, options :: List<batch.Placement>,
    rest :: List<PolicyChoice>, current :: Branch, incoming :: TiesVisit,
    conflicts :: batch.Conflict) -> TiesVisit:
  cases (TiesVisit) incoming:
    | ties-exhausted(_) => incoming
    | ties-visited(_, _, _, _) =>
      cases (List) options:
        | empty => incoming
        | link(slot, later) =>
          if conflicts(slot, current.placed):
            visit-tied-options(job, later, rest, current, incoming, conflicts)
          else:
            next = visit-ties(rest, choose(job, slot, current), incoming, conflicts)
            visit-tied-options(job, later, rest, current, next, conflicts)
          end
      end
  end
end

# One shared fuel counter accounts for every entered search state. A failed
# budget returns only effort, never a partial tie set. Strict pruning retains
# possible equal leaves and reverse-accumulation restores canonical DFS order.
fun solve-policy-ties(choices :: List<PolicyChoice>, limit :: Number,
    conflicts :: batch.Conflict) -> TiesReport:
  if not(num-is-integer(limit)) or (limit < 1) or (limit > 100000):
    ties-rejected("state limit must be between 1 and 100000")
  else:
    empty-branch = branch(empty, empty, score(counts(0, 0, 0, 0), 0, 0))
    missing = score(counts(-1, 0, 0, 0), 0, 0)
    cases (TiesVisit) visit-ties(choices, empty-branch, ties-visited(missing, empty, limit, 0), conflicts):
      | ties-exhausted(pruned) => ties-unproved(batch.search-effort(limit, pruned))
      | ties-visited(best, reversed, remaining, pruned) =>
        plans = reversed.reverse().map(lam(found :: Branch):
          batch.solved(found.placed.reverse(), found.dropped.reverse(), found.objective.shift)
        end)
        ties-certified(plans, best, batch.search-effort(limit - remaining, pruned))
    end
  end
end

# Independent recomputation: count by filtering the whole request list against
# the selected IDs, then compare every original placement with the actual plan.
# The optimizer's incremental score and pruning predicate are never consulted.
fun selected-at(tier :: Number, jobs :: List<PolicyRequest>, placed :: List<batch.Placement>) -> Number:
  jobs.filter(lam(job :: PolicyRequest):
    (job.tier == tier) and placed.any(lam(slot :: batch.Placement):
      slot.request-id == job.base.base.base.id
    end)
  end).length()
end

fun changed-priors(jobs :: List<PolicyRequest>, placed :: List<batch.Placement>) -> Number:
  jobs.filter(lam(job :: PolicyRequest):
    cases (Option) job.previous:
      | none => false
      | some(old) => not(placed.any(lam(slot :: batch.Placement): slot == old end))
    end
  end).length()
end

fun recompute(placed :: List<batch.Placement>, jobs :: List<PolicyRequest>,
    shift :: Number) -> Score:
  score(counts(selected-at(3, jobs, placed), selected-at(2, jobs, placed),
      selected-at(1, jobs, placed), selected-at(0, jobs, placed)),
    changed-priors(jobs, placed), shift)
end

fun check-policy(plan :: batch.Plan, claimed :: Score, jobs :: List<PolicyRequest>,
    catalog :: List<rooms.Room>, exclusive-bookings :: List<batch.ResourceBooking>,
    pools :: List<capacity.Pool>, held :: List<capacity.Held>) -> verify.Verification:
  cases (Option) policy-error(jobs):
    | some(reason) => verify.failed(reason)
    | none =>
      cases (verify.Verification) independent.check-capacity(plan,
          jobs.map(lam(job :: PolicyRequest): job.base end), catalog, exclusive-bookings, pools, held):
        | failed(reason) => verify.failed(reason)
        | feasible(count, shift) =>
          cases (batch.Plan) plan:
            | solved(placed, _, _) =>
              if recompute(placed, jobs, shift) == claimed: verify.feasible(count, shift)
              else: verify.failed("policy score disagrees with placement evidence")
              end
            | else => verify.failed("there is no completed policy plan")
          end
      end
  end
end
