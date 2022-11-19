provide *
provide-types *

data Interval:
  | span(start :: Number, stop :: Number)
end

data Repair:
  | placed(start :: Number)
  | no-capacity
  | invalid-input(reason :: String)
end

fun valid-span(block :: Interval) -> Boolean:
  num-is-integer(block.start) and num-is-integer(block.stop) and
    (block.start < block.stop)
end

fun valid-blocks(blocked :: List<Interval>) -> Boolean:
  cases (List) blocked:
    | empty => true
    | link(block, rest) => valid-span(block) and valid-blocks(rest)
  end
end

fun overlaps(start :: Number, stop :: Number, block :: Interval) -> Boolean:
  (start < block.stop) and (block.start < stop)
end

fun fits(start :: Number, stop :: Number, blocked :: List<Interval>) -> Boolean:
  cases (List) blocked:
    | empty => true
    | link(block, rest) =>
      if overlaps(start, stop, block): false
      else: fits(start, stop, rest)
      end
  end
end

# Scan in increasing order. A tied proposal never replaces the earlier one.
fun nearest(candidate :: Number, last :: Number, duration :: Number,
    preferred :: Number, blocked :: List<Interval>, best :: Repair) -> Repair:
  if candidate > last: best
  else if fits(candidate, candidate + duration, blocked):
    cases (Repair) best:
      | placed(previous) =>
        if num-abs(candidate - preferred) < num-abs(previous - preferred):
          nearest(candidate + 1, last, duration, preferred, blocked, placed(candidate))
        else:
          nearest(candidate + 1, last, duration, preferred, blocked, best)
        end
      | else => nearest(candidate + 1, last, duration, preferred, blocked, placed(candidate))
    end
  else: nearest(candidate + 1, last, duration, preferred, blocked, best)
  end
end

fun input-error(window :: Interval, duration :: Number, preferred :: Number,
    blocked :: List<Interval>) -> Option<String>:
  if not(valid-span(window)): some("invalid search window")
  else if (window.stop - window.start) > 10080: some("window exceeds one week")
  else if not(num-is-integer(duration)) or (duration <= 0):
    some("duration must be positive whole minutes")
  else if not(num-is-integer(preferred)): some("preferred start must be a whole minute")
  else if not(valid-blocks(blocked)): some("invalid blocked interval")
  else: none
  end
end

fun propose(window :: Interval, duration :: Number, preferred :: Number,
    blocked :: List<Interval>) -> Repair:
  cases (Option) input-error(window, duration, preferred, blocked):
    | some(reason) => invalid-input(reason)
    | none => nearest(window.start, window.stop - duration, duration, preferred, blocked, no-capacity)
  end
end

check "single-room schedule repair":
  propose(span(0, 60), 10, 25, [list: span(20, 30)]) is placed(30)
  propose(span(0, 60), 10, 25, [list: span(20, 40)]) is placed(10)
  propose(span(0, 60), 10, 25, [list: span(25, 35)]) is placed(15)
  propose(span(0, 20), 10, 10, [list: span(0, 10)]) is placed(10)
  propose(span(0, 20), 10, 0, [list: span(0, 20)]) is no-capacity
  propose(span(0, 20), 21, 0, [list:]) is no-capacity
  propose(span(0, 20), 0, 0, [list:]) is invalid-input("duration must be positive whole minutes")
  propose(span(0, 20), 10, 0, [list: span(5, 5)]) is invalid-input("invalid blocked interval")
end
