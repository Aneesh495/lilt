import file("../src/repair.arr") as repair
import file("../src/gaps.arr") as gaps

window-small = repair.span(0, 12)

fun match-preferences(preferences :: List<Number>, duration :: Number,
    blocked :: List<repair.Interval>) -> Boolean:
  cases (List) preferences:
    | empty => true
    | link(preferred, rest) =>
      (gaps.propose-fast(window-small, duration, preferred, blocked) ==
        repair.propose(window-small, duration, preferred, blocked)) and
        match-preferences(rest, duration, blocked)
  end
end

fun match-durations(durations :: List<Number>, blocked :: List<repair.Interval>) -> Boolean:
  cases (List) durations:
    | empty => true
    | link(duration, rest) =>
      match-preferences([list: -2, 0, 1, 3, 5, 6, 8, 11, 12, 15], duration, blocked) and
        match-durations(rest, blocked)
  end
end

fun match-configurations(configurations :: List<List<repair.Interval>>) -> Boolean:
  cases (List) configurations:
    | empty => true
    | link(blocked, rest) =>
      match-durations([list: 1, 2, 3, 4, 8, 12, 13], blocked) and match-configurations(rest)
  end
end

sp = repair.span
fixtures = [list:
  [list:], [list: sp(2, 6)], [list: sp(-3, 2), sp(7, 15)],
  [list: sp(7, 12), sp(1, 4), sp(4, 7)], [list: sp(3, 8), sp(2, 4), sp(1, 10)],
  [list: sp(-2, 0), sp(12, 15)], [list: sp(3, 5), sp(3, 8)],
  [list: sp(0, 4), sp(0, 2)], [list: sp(0, 12)], [list: sp(2, 3), sp(7, 8)],
  [list: sp(-4, -2), sp(1, 2), sp(2, 3), sp(8, 11)], [list: sp(4, 5), sp(5, 6)]]

check "ordered free windows and candidate selection":
  gaps.free-windows(sp(0, 15), [list: sp(8, 11), sp(3, 8), sp(-2, 1), sp(5, 7)]) is
    [list: sp(1, 3), sp(11, 15)]
  gaps.free-windows(sp(0, 8), [list: sp(8, 10), sp(-2, 0)]) is [list: sp(0, 8)]
  gaps.propose-fast(sp(0, 20), 5, 8, [list: sp(8, 13)]) is repair.placed(3)
  gaps.propose-fast(sp(0, 20), 5, 8, [list: sp(0, 20)]) is repair.no-capacity
  gaps.propose-fast(sp(0, 20), 5, 8, [list: sp(10, 10)]) is repair.invalid-input("invalid blocked interval")
  match-configurations(fixtures) is true
end
