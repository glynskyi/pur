/// `sum of form <= limit` over integer unknowns. Its negation is
/// `form >= limit + 1`.
final class const Bound(final Map<int, BigInt> form, final BigInt limit);

/// One line of a refutation. A clause is a list of literals. Literal `2 * a`
/// states atom `a`, `2 * a + 1` denies it.
sealed class const Step(final List<int> clause);

/// A clause that has to hold in every model.
final class const Given(super.clause) extends Step;

/// Denying every literal adds up to `0 < 0` with these positive weights.
final class const Lemma(super.clause, final List<BigInt> weights) extends Step;

/// Denying every literal contradicts the earlier clauses [hints] in turn.
final class const Derived(super.clause, final List<int> hints) extends Step;

/// Replays a refutation. This function doesn't share code with the search,
/// so a bug in the search can lose a proof but can't invent one.
bool certify(List<Step> steps, List<Bound?> atoms) {
  for (var i = 0; i < steps.length; i++) {
    if (steps[i].clause.any(
      (literal) => literal < 0 || (literal >> 1) >= atoms.length,
    )) {
      return false;
    }
    final valid = switch (steps[i]) {
      Given() => true,
      Lemma(:final clause, :final weights) => _adds(clause, weights, atoms),
      Derived(:final clause, :final hints) =>
        hints.every((h) => h >= 0 && h < i) &&
            _follows(clause, hints.map((h) => steps[h].clause)),
    };
    if (!valid) return false;
    if (steps[i].clause.isEmpty) return true;
  }
  return false;
}

bool _adds(List<int> clause, List<BigInt> weights, List<Bound?> atoms) {
  if (clause.length != weights.length) return false;
  final sum = <int, BigInt>{};
  var rest = BigInt.zero;
  for (var i = 0; i < clause.length; i++) {
    final bound = atoms[clause[i] >> 1], weight = weights[i];
    if (bound == null || weight <= BigInt.zero) return false;
    // A denied `not (form <= n)` is `form - n <= 0`. A denied `form <= n`
    // is `n + 1 - form <= 0`.
    final upper = clause[i].isOdd;
    rest += weight * (upper ? -bound.limit : bound.limit + BigInt.one);
    bound.form.forEach((x, factor) {
      sum[x] = (sum[x] ?? BigInt.zero) + (upper ? weight : -weight) * factor;
    });
  }
  return rest > BigInt.zero && sum.values.every((n) => n == BigInt.zero);
}

bool _follows(List<int> clause, Iterable<List<int>> hints) {
  final holds = {for (final literal in clause) literal ^ 1};
  for (final hint in hints) {
    int? last;
    for (final literal in hint) {
      if (holds.contains(literal ^ 1) || literal == last) continue;
      if (last != null) return false;
      last = literal;
    }
    if (last == null) return true;
    holds.add(last);
  }
  return false;
}
