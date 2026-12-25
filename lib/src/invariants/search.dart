import '../linear.dart' show Inconclusive;
import 'certificate.dart';
import 'ratio.dart';
import 'simplex.dart';

typedef _Level = ({int trail, int bounds, int scan});

/// Conflict-driven search over propositions and integer bounds. Unknowns,
/// atoms and clauses can be added between calls to [solve].
final class Search {
  Search({this.effort = 20000});

  /// Conflicts and splits before giving up. Keeps results reproducible.
  final int effort;

  /// The refutation so far, for [certify].
  final steps = <Step>[];
  final atoms = <Bound?>[];

  // The search reorders its own copies. A certificate is never touched.
  final _clauses = <List<int>>[];

  final _simplex = Simplex();
  final _unknowns = <int>[];
  final _forms = <String, int>{};
  // Atoms of each simplex variable by increasing limit.
  final _bounds = <int, List<int>>{};
  final _variable = <int>[];

  final _truth = <int?>[];
  final _depth = <int>[];
  final _reason = <int>[];
  final _unit = <int?>[];
  final _activity = <double>[];
  final _watches = <List<int>>[];
  final _open = <List<int>>[];
  final _trail = <int>[];
  final _levels = <_Level>[];
  var _head = 0, _checked = 0, _scan = 0, _work = 0;
  var _gain = 1.0;
  bool _refuted = false;

  /// A new integer unknown.
  int unknown() {
    _unknowns.add(_simplex.variable());
    return _unknowns.length - 1;
  }

  /// Value of an unknown after [solve] returned true.
  BigInt value(int unknown) => _simplex[_unknowns[unknown]].numerator;

  /// A literal for a new proposition.
  int proposition() => _atom(null, -1) * 2;

  int _atom(Bound? bound, int variable) {
    atoms.add(bound);
    _variable.add(variable);
    _truth.add(null);
    _depth.add(0);
    _reason.add(-1);
    _unit.add(null);
    _activity.add(0);
    _watches
      ..add([])
      ..add([]);
    return atoms.length - 1;
  }

  /// A literal for `form <= limit`. [form] must not be empty.
  int atMost(Map<int, BigInt> form, BigInt limit) {
    final names = form.keys.toList()..sort();
    final gcd = form.values.fold(BigInt.zero, (g, n) => g.gcd(n));
    final flip = form[names.first]!.isNegative;
    final unit = flip ? -gcd : gcd;
    final normal = {for (final x in names) x: form[x]! ~/ unit};
    // Rounding the limit is exact because every form is an integer.
    final top = (limit - limit % gcd) ~/ gcd;
    final variable = _forms.putIfAbsent('$normal', () {
      if (normal.length == 1) return _unknowns[names.single];
      return _simplex.form({
        for (final x in names) _unknowns[x]: Ratio.whole(normal[x]!),
      });
    });
    return flip
        ? _bound(normal, variable, -top - BigInt.one) ^ 1
        : _bound(normal, variable, top);
  }

  int _bound(Map<int, BigInt> form, int variable, BigInt limit) {
    final known = _bounds[variable] ??= [];
    var at = 0;
    while (at < known.length && atoms[known[at]]!.limit < limit) {
      at++;
    }
    if (at < known.length && atoms[known[at]]!.limit == limit) {
      return known[at] * 2;
    }
    _return(0);
    final atom = _atom(Bound(form, limit), variable);
    known.insert(at, atom);
    // Chain neighbours, so one bound decides all weaker ones.
    void implies(int a, int b) =>
        _attach(_record(Lemma([a * 2 + 1, b * 2], [BigInt.one, BigInt.one])));
    if (at > 0) implies(known[at - 1], atom);
    if (at + 1 < known.length) implies(atom, known[at + 1]);
    return atom * 2;
  }

  /// Require at least one of [literals].
  void add(List<int> literals) {
    final clause = {...literals}.toList();
    if (clause.any((l) => clause.contains(l ^ 1))) return;
    _return(0);
    _open.add(clause);
    _attach(_record(Given(clause)));
  }

  int _record(Step step) {
    steps.add(step);
    _clauses.add([...step.clause]);
    return steps.length - 1;
  }

  bool? _holds(int literal) {
    final truth = _truth[literal >> 1];
    return truth == null ? null : truth == literal & 1;
  }

  // Watch two literals that are not false yet, or the latest false ones.
  List<int> _watch(int id) {
    final clause = _clauses[id];
    int rank(int l) => _holds(l) == false ? _depth[l >> 1] : 1 << 30;
    clause.sort((a, b) {
      final order = rank(b).compareTo(rank(a));
      return order == 0 ? a.compareTo(b) : order;
    });
    if (clause.length > 1) {
      _watches[clause[0]].add(id);
      _watches[clause[1]].add(id);
    }
    return clause;
  }

  void _attach(int id) {
    final clause = _watch(id);
    if (clause.isEmpty || _holds(clause[0]) == false) return _refute(id);
    if (clause.length == 1 || _holds(clause[1]) == false) {
      if (_holds(clause[0]) == null) _assign(clause[0], id);
    }
  }

  void _refute(int id) {
    if (_refuted) return;
    _refuted = true;
    _record(Derived([], [for (final l in _clauses[id]) _unit[l >> 1]!, id]));
  }

  void _assign(int literal, int reason) {
    final atom = literal >> 1;
    _truth[atom] = literal & 1;
    _depth[atom] = _levels.length;
    _reason[atom] = reason;
    _trail.add(literal);
    if (_levels.isNotEmpty) return;
    final clause = _clauses[reason];
    _unit[atom] = clause.length == 1
        ? reason
        : _record(
            Derived(
              [literal],
              [
                for (final l in clause)
                  if (l != literal) _unit[l >> 1]!,
                reason,
              ],
            ),
          );
  }

  void _return(int level) {
    if (_levels.length <= level) return;
    final (:trail, :bounds, :scan) = _levels[level];
    _levels.length = level;
    while (_trail.length > trail) {
      _truth[_trail.removeLast() >> 1] = null;
    }
    _simplex.undo(bounds);
    _head = _checked = trail;
    _scan = scan;
  }

  int? _propagate() {
    while (true) {
      while (_head < _trail.length) {
        final denied = _trail[_head++] ^ 1;
        final watching = _watches[denied];
        var kept = 0;
        for (var i = 0; i < watching.length; i++) {
          final id = watching[i], clause = _clauses[id];
          if (clause[0] == denied) {
            clause[0] = clause[1];
            clause[1] = denied;
          }
          watching[kept++] = id;
          if (_holds(clause[0]) == true) continue;
          var moved = false;
          for (var k = 2; k < clause.length; k++) {
            if (_holds(clause[k]) == false) continue;
            clause[1] = clause[k];
            clause[k] = denied;
            _watches[clause[1]].add(id);
            moved = true;
            break;
          }
          if (moved) {
            kept--;
          } else if (_holds(clause[0]) == false) {
            for (i++; i < watching.length; i++) {
              watching[kept++] = watching[i];
            }
            watching.length = kept;
            return id;
          } else {
            _assign(clause[0], id);
          }
        }
        watching.length = kept;
      }
      if (_checked == _trail.length) return null;
      while (_checked < _trail.length) {
        final literal = _trail[_checked++];
        final bound = atoms[literal >> 1];
        if (bound == null) continue;
        final upper = literal.isEven;
        final clash = _simplex.limit(
          _variable[literal >> 1],
          Ratio.whole(upper ? bound.limit : bound.limit + BigInt.one),
          literal,
          upper: upper,
        );
        if (clash != null) return _explain(clash);
      }
      if (_simplex.check() case final clash?) return _explain(clash);
    }
  }

  int _explain(List<Weight> clash) {
    final scale = clash.fold(
      BigInt.one,
      (n, w) => n * w.$2.denominator ~/ n.gcd(w.$2.denominator),
    );
    final id = _record(
      Lemma(
        [for (final (literal, _) in clash) literal ^ 1],
        [
          for (final (_, weight) in clash)
            weight.numerator * (scale ~/ weight.denominator),
        ],
      ),
    );
    _watch(id);
    return id;
  }

  // Learn the first assignment that all paths to the conflict go through.
  void _learn(int conflict) {
    var clause = _clauses[conflict];
    final top = clause.fold(
      0,
      (n, l) => _depth[l >> 1] > n ? _depth[l >> 1] : n,
    );
    if (top == 0) return _refute(conflict);
    _return(top);
    final seen = <int>{};
    final learned = <int>[];
    final units = <int>[], hints = [conflict];
    var open = 0, at = _trail.length;
    int pivot;
    while (true) {
      for (final literal in clause) {
        final atom = literal >> 1;
        if (!seen.add(atom)) continue;
        if (_depth[atom] == 0) {
          units.add(_unit[atom]!);
          continue;
        }
        _activity[atom] += _gain;
        if (_depth[atom] == top) {
          open++;
        } else {
          learned.add(literal);
        }
      }
      do {
        at--;
      } while (!seen.contains(_trail[at] >> 1));
      pivot = _trail[at];
      if (--open == 0) break;
      final reason = _reason[pivot >> 1];
      hints.add(reason);
      clause = _clauses[reason];
    }
    _gain *= 1.05;
    if (_gain > 1e100) {
      for (var i = 0; i < _activity.length; i++) {
        _activity[i] *= 1e-100;
      }
      _gain *= 1e-100;
    }
    final back = learned.fold(
      0,
      (n, l) => _depth[l >> 1] > n ? _depth[l >> 1] : n,
    );
    _return(back);
    final id = _record(
      Derived([pivot ^ 1, ...learned], [...units, ...hints.reversed]),
    );
    _attach(id);
  }

  // Satisfy given clauses in order. Prefer literals that the current
  // arithmetic assignment already makes true.
  int? _choose() {
    for (; _scan < _open.length; _scan++) {
      int? best;
      var agrees = false, satisfied = false;
      for (final literal in _open[_scan]) {
        final truth = _holds(literal);
        if (truth == true) {
          satisfied = true;
          break;
        }
        if (truth == false) continue;
        final fits = _fits(literal);
        if (best == null ||
            fits && !agrees ||
            fits == agrees && _activity[literal >> 1] > _activity[best >> 1]) {
          (best, agrees) = (literal, fits);
        }
      }
      if (!satisfied) return best;
    }
    return null;
  }

  bool _fits(int literal) {
    final bound = atoms[literal >> 1];
    if (bound == null) return false;
    final value = _simplex[_variable[literal >> 1]];
    return value.compareTo(Ratio.whole(bound.limit)) <= 0 == literal.isEven;
  }

  /// Finds integers that satisfy all clauses. Returns false only together
  /// with a complete refutation in [steps].
  bool solve() {
    _work = 0;
    while (!_refuted) {
      final conflict = _propagate();
      if (conflict != null) {
        if (++_work > effort) {
          throw const Inconclusive('Too many cases. Split the proof.');
        }
        _learn(conflict);
        continue;
      }
      if (_choose() case final next?) {
        _levels.add((trail: _trail.length, bounds: _simplex.mark, scan: _scan));
        _assign(next, -1);
        continue;
      }
      final x = _unknowns.indexWhere((v) => !_simplex[v].isWhole);
      if (x < 0) return true;
      if ((_work += 16) > effort) {
        throw const Inconclusive('Could not round the witness to integers.');
      }
      final below = atMost({x: BigInt.one}, _simplex[_unknowns[x]].floor);
      _return(0);
      _open.add([below, below ^ 1]);
    }
    return false;
  }
}
