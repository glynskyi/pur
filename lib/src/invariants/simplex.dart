import 'ratio.dart';

/// A literal and its weight in a contradictory sum of inequalities.
typedef Weight = (int literal, Ratio factor);

final class const _Limit(final Ratio at, final int literal);

/// Rational bounds on linear forms (Dutertre and de Moura, CAV 2006).
/// Every bound remembers the literal that imposed it.
final class Simplex {
  // basic variable -> nonbasic variables with their factors.
  final _rows = <int, Map<int, Ratio>>{};
  // nonbasic variable -> rows that mention it.
  final _uses = <Set<int>>[];
  final _values = <Ratio>[];
  final _low = <_Limit?>[];
  final _high = <_Limit?>[];
  final _undo = <(int, bool, _Limit?)>[];
  int pivots = 0;

  Ratio operator [](int variable) => _values[variable];
  int get mark => _undo.length;

  int variable() {
    _uses.add({});
    _low.add(null);
    _high.add(null);
    _values.add(Ratio.zero);
    return _values.length - 1;
  }

  /// A variable that always equals the sum of [parts].
  int form(Map<int, Ratio> parts) {
    final row = <int, Ratio>{};
    var value = Ratio.zero;
    parts.forEach((x, factor) {
      value += _values[x] * factor;
      if (_rows[x] case final known?) {
        known.forEach((y, f) => _increase(row, y, f * factor));
      } else {
        _increase(row, x, factor);
      }
    });
    final result = variable();
    _values[result] = value;
    _rows[result] = row;
    for (final x in row.keys) {
      _uses[x].add(result);
    }
    return result;
  }

  static void _increase(Map<int, Ratio> row, int x, Ratio by) {
    final sum = (row[x] ?? Ratio.zero) + by;
    if (sum.isZero) {
      row.remove(x);
    } else {
      row[x] = sum;
    }
  }

  void undo(int mark) {
    while (_undo.length > mark) {
      final (x, upper, previous) = _undo.removeLast();
      (upper ? _high : _low)[x] = previous;
    }
  }

  /// Impose a bound. Returns a contradiction with the opposite bound, if any.
  List<Weight>? limit(int x, Ratio at, int literal, {required bool upper}) {
    final own = upper ? _high : _low;
    final sign = upper ? 1 : -1;
    if (own[x] case final known? when at.compareTo(known.at) * sign >= 0) {
      return null;
    }
    if ((upper ? _low : _high)[x] case final opposite?
        when at.compareTo(opposite.at) * sign < 0) {
      return [(literal, Ratio.one), (opposite.literal, Ratio.one)];
    }
    _undo.add((x, upper, own[x]));
    own[x] = _Limit(at, literal);
    if (!_rows.containsKey(x) && _values[x].compareTo(at) * sign > 0) {
      _shift(x, at - _values[x]);
    }
    return null;
  }

  void _shift(int x, Ratio by) {
    _values[x] += by;
    for (final row in _uses[x]) {
      _values[row] += _rows[row]![x]! * by;
    }
  }

  /// Restore every bound, or explain why that is impossible.
  List<Weight>? check() {
    for (var steps = 0; ; steps++) {
      int? broken;
      var below = false;
      for (final x in _rows.keys) {
        if (broken != null && x > broken) continue;
        final value = _values[x];
        final low = _low[x], high = _high[x];
        if (low != null && value < low.at) {
          (broken, below) = (x, true);
        } else if (high != null && value > high.at) {
          (broken, below) = (x, false);
        }
      }
      if (broken == null) return null;
      final row = _rows[broken]!;
      int? entering;
      // The least used column keeps rows sparse. Bland's rule ends cycles.
      int cost(int x) => steps < 64 ? _uses[x].length * 65536 + x : x;
      row.forEach((x, factor) {
        final rises = below == factor.sign > 0;
        final stop = rises ? _high[x] : _low[x];
        if (stop != null && stop.at == _values[x]) return;
        if (entering == null || cost(x) < cost(entering!)) entering = x;
      });
      final own = below ? _low[broken]! : _high[broken]!;
      if (entering == null) {
        return [
          (own.literal, Ratio.one),
          for (final MapEntry(key: x, value: factor) in row.entries)
            (
              (below == factor.sign > 0 ? _high[x] : _low[x])!.literal,
              factor.sign < 0 ? -factor : factor,
            ),
        ];
      }
      _pivot(broken, entering!, own.at);
    }
  }

  // [leaving] becomes nonbasic with the value [at].
  void _pivot(int leaving, int entering, Ratio at) {
    pivots++;
    final row = _rows.remove(leaving)!;
    final inverse = row.remove(entering)!.inverse;
    _uses[entering].remove(leaving);
    final by = (at - _values[leaving]) * inverse;
    _values[leaving] = at;
    _shift(entering, by);
    final solved = <int, Ratio>{leaving: inverse};
    row.forEach((x, factor) {
      _uses[x].remove(leaving);
      solved[x] = -(factor * inverse);
    });
    for (final other in _uses[entering]) {
      final target = _rows[other]!;
      final factor = target.remove(entering)!;
      solved.forEach((x, f) {
        final before = target.containsKey(x);
        _increase(target, x, f * factor);
        final after = target.containsKey(x);
        if (after && !before) _uses[x].add(other);
        if (before && !after) _uses[x].remove(other);
      });
    }
    _uses[entering] = {};
    _rows[entering] = solved;
    for (final x in solved.keys) {
      _uses[x].add(entering);
    }
  }
}
