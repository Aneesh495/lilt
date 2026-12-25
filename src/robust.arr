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
