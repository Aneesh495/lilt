provide *
import file("repair.arr") as repair

# Walk blocks in start order. Cursor is the end of the union of all
# earlier blocks clipped to the search window, or the window's left edge.
fun scan(cursor :: Number, right :: Number, blocks :: List<repair.Interval>,
    reversed :: List<repair.Interval>) -> List<repair.Interval>:
  if cursor >= right: reversed.reverse()
  else:
    cases (List) blocks:
      | empty => link(repair.span(cursor, right), reversed).reverse()
      | link(block, rest) =>
        if block.start >= right:
          link(repair.span(cursor, right), reversed).reverse()
        else if block.stop <= cursor: scan(cursor, right, rest, reversed)
        else if block.start <= cursor:
          scan(num-min(block.stop, right), right, rest, reversed)
        else:
          scan(num-min(block.stop, right), right, rest,
            link(repair.span(cursor, block.start), reversed))
        end
    end
  end
end

fun free-windows(window :: repair.Interval,
    blocked :: List<repair.Interval>) -> List<repair.Interval>:
  sorted-blocks = blocked.sort-by(
    lam(a :: repair.Interval, b :: repair.Interval): a.start < b.start end,
    lam(a :: repair.Interval, b :: repair.Interval): a.start == b.start end)
  scan(window.start, window.stop, sorted-blocks, empty)
end

# Feasible starts within a gap are the closed interval [start, stop - duration].
# Clamping the preferred minute is optimal within that interval.
fun compare(candidate :: Number, preferred :: Number,
    best :: repair.Repair) -> repair.Repair:
  cases (repair.Repair) best:
    | placed(previous) =>
      d-current = num-abs(candidate - preferred)
      d-previous = num-abs(previous - preferred)
      if (d-current < d-previous) or ((d-current == d-previous) and (candidate < previous)):
        repair.placed(candidate)
      else: best
      end
    | else => repair.placed(candidate)
  end
end

fun best-gap(gaps :: List<repair.Interval>, duration :: Number, preferred :: Number,
    best :: repair.Repair) -> repair.Repair:
  cases (List) gaps:
    | empty => best
    | link(gap, rest) =>
      last = gap.stop - duration
      if last < gap.start: best-gap(rest, duration, preferred, best)
      else:
        clamped = num-max(gap.start, num-min(last, preferred))
        best-gap(rest, duration, preferred, compare(clamped, preferred, best))
      end
  end
end

fun propose-fast(window :: repair.Interval, duration :: Number, preferred :: Number,
    blocked :: List<repair.Interval>) -> repair.Repair:
  cases (Option) repair.input-error(window, duration, preferred, blocked):
    | some(reason) => repair.invalid-input(reason)
    | none => best-gap(free-windows(window, blocked), duration, preferred, repair.no-capacity)
  end
end
