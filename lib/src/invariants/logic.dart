import 'package:smtlib/smtlib.dart';

import '../decisions.dart';
import '../linear.dart';
import 'certificate.dart';
import 'search.dart';

final zero = Linear.number(BigInt.zero);
final one = Linear.one;
final lowest = Linear.number(-(BigInt.one << 63));
final highest = Linear.number((BigInt.one << 63) - BigInt.one);

/// A propositional combination of affine integer inequalities. The same
/// obligation can be checked locally or sent to an external solver.
sealed class const Fact() {
  Fact get not => switch (this) {
    _Constant(:final yes) => truth(!yes),
    _Not(:final term) => term,
    _Le(:final row) => le(one, row),
    _ => _Not(this),
  };

  Fact and(Fact b) {
    if (this == no || b == no) return no;
    if (this == yes) return b;
    if (b == yes || b == this) return this;
    return _And(this, b);
  }

  Fact or(Fact b) => not.and(b.not).not;
  Fact implies(Fact b) => not.or(b);
  Fact iff(Fact b) => implies(b).and(b.implies(this));

  bool holds(Model m) => switch (this) {
    _Constant(:final yes) => yes,
    _Le(:final row) => row.evaluate(m) <= BigInt.zero,
    _Not(:final term) => !term.holds(m),
    _And(:final a, :final b) => a.holds(m) && b.holds(m),
  };

  Fact substitute(Linear Function(Linear) change) => switch (this) {
    _Constant() => this,
    _Le(:final row) => le(change(row), zero),
    _Not(:final term) => term.substitute(change).not,
    _And(:final a, :final b) => a.substitute(change).and(b.substitute(change)),
  };

  void collect(Set<String> names, Set<Fact> seen) {
    if (!seen.add(this)) return;
    if (seen.length > 4096) {
      throw const Inconclusive('Too many terms in a loop proof.');
    }
    switch (this) {
      case _Constant():
        break;
      case _Le(:final row):
        names.addAll(row.terms.keys);
      case _Not(:final term):
        term.collect(names, seen);
      case _And(:final a, :final b):
        a.collect(names, seen);
        b.collect(names, seen);
    }
  }
}

final class const _Constant(final bool yes) extends Fact;
final class const _Le(final Linear row) extends Fact;
final class const _Not(final Fact term) extends Fact;
final class const _And(final Fact a, final Fact b) extends Fact;

const yes = _Constant(true), no = _Constant(false);
Fact truth(bool b) => b ? yes : no;
Fact le(Linear x, Linear y) {
  final row = x - y;
  return row.terms.isEmpty ? truth(row.constant <= BigInt.zero) : _Le(row);
}

Fact lt(Linear x, Linear y) => le(x + one, y);
Fact equal(Linear x, Linear y) => le(x, y).and(le(y, x));
Fact nativeRange(Linear n) => le(lowest, n).and(le(n, highest));

/// A satisfying assignment disproves an implication in the abstract model.
/// Failure to validate either kind of answer must never discharge a goal.
Model? solveFacts(Decisions backend, List<Fact> facts) {
  if (facts.contains(no)) return null;
  final names = <String>{}, seen = <Fact>{};
  for (final f in facts) {
    f.collect(names, seen);
  }
  if (names.isEmpty) return const {};
  if (backend is ExternalDecisions) {
    final ints = <String, SmtInt>{};
    final memo = <Fact, SmtBool>{};
    final z = SmtInt.value(0);
    SmtInt term(Linear row) {
      var result = SmtInt.number(row.constant);
      for (final entry in row.terms.entries) {
        final x = ints.putIfAbsent(entry.key, () => SmtInt.variable(entry.key));
        result = result + SmtInt.number(entry.value) * x;
      }
      return result;
    }

    SmtBool encode(Fact f) => memo.putIfAbsent(
      f,
      () => switch (f) {
        _Constant(:final yes) => yes ? z.eq(z) : z.lt(z),
        _Le(:final row) => term(row).le(z),
        _Not(:final term) => encode(term).not(),
        _And(:final a, :final b) => encode(a).and(encode(b)),
      },
    );
    final problem = SmtProblem(facts.where((f) => f != yes).map(encode));
    return backend.query(problem);
  }
  final search = Search();
  final ids = {for (final name in names) name: search.unknown()};
  final memo = <Fact, int>{};
  int encode(Fact f) => memo.putIfAbsent(f, () {
    switch (f) {
      case _Constant():
        throw const Inconclusive('Unexpected nested constant.');
      case _Le(:final row):
        return search.atMost({
          for (final e in row.terms.entries) ids[e.key]!: e.value,
        }, -row.constant);
      case _Not(:final term):
        return encode(term) ^ 1;
      case _And(:final a, :final b):
        final x = encode(a), y = encode(b);
        if (x == y) return x;
        final both = search.proposition();
        search
          ..add([both ^ 1, x])
          ..add([both ^ 1, y])
          ..add([both, x ^ 1, y ^ 1]);
        return both;
    }
  });
  for (final f in facts) {
    if (f != yes) search.add([encode(f)]);
  }
  if (!search.solve()) {
    if (!certify(search.steps, search.atoms)) {
      throw const Inconclusive('Could not replay the integer refutation.');
    }
    return null;
  }
  final model = {
    for (final entry in ids.entries) entry.key: search.value(entry.value),
  };
  if (!facts.every((f) => f.holds(model))) {
    throw const Inconclusive('Could not validate the loop state.');
  }
  return model;
}
