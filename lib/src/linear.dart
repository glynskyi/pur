// Integer affine forms. A constraint is a form <= 0. BigInt is intentional:
// even when the program doesn't overflow, elimination can have large products.
final class Linear {
  Linear(this.terms, this.constant);
  Linear.variable(String name) : this({name: BigInt.one}, BigInt.zero);
  Linear.number(BigInt n) : this(const {}, n);

  final Map<String, BigInt> terms;
  final BigInt constant;
  static final one = Linear.number(BigInt.one);

  Linear operator +(Linear other) {
    final sum = {...terms};
    for (final MapEntry(:key, :value) in other.terms.entries) {
      final n = (sum[key] ?? BigInt.zero) + value;
      if (n == BigInt.zero) {
        sum.remove(key);
      } else {
        sum[key] = n;
      }
    }
    return Linear(sum, constant + other.constant);
  }

  Linear operator -() => scaled(-BigInt.one);
  Linear operator -(Linear other) => this + -other;

  Linear scaled(BigInt factor) => Linear({
    if (factor != BigInt.zero)
      for (final e in terms.entries) e.key: factor * e.value,
  }, constant * factor);

  BigInt evaluate(Map<String, BigInt> model) => terms.entries.fold(
    constant,
    (total, term) => total + term.value * model[term.key]!,
  );

  // a*x + b*y <= n implies (a/g)*x + (b/g)*y <= floor(n/g)
  // for g = gcd(a,b). This tightening is exact for integer inputs.
  Linear _normalize() {
    final gcd = terms.values.fold(BigInt.zero, (g, a) => g.gcd(a));
    if (gcd <= BigInt.one) return this;
    return Linear(
      terms.map((k, v) => MapEntry(k, v ~/ gcd)),
      -_floor(-constant, gcd),
    );
  }
}

BigInt _floor(BigInt n, BigInt positive) => (n - n % positive) ~/ positive;

/// Failure to decide is distinct from an unsatisfiable system.
final class Inconclusive implements Exception {
  const Inconclusive(this.reason);
  final String reason;
}

/// Returns a satisfying integer assignment, or null only for a contradiction.
/// Fourier–Motzkin projection can lose integrality. If a projected witness
/// cannot be lifted, fail closed instead of assuming the path is impossible.
Map<String, BigInt>? solve(List<Linear> constraints) {
  final rows = <Linear>[];
  final counts = <String, (int, int)>{};
  for (final row in constraints) {
    if (row.terms.isEmpty) {
      if (row.constant > BigInt.zero) return null;
      continue;
    }
    rows.add(row._normalize());
    for (final e in row.terms.entries) {
      final (lower, upper) = counts[e.key] ?? (0, 0);
      counts[e.key] = e.value.isNegative
          ? (lower + 1, upper)
          : (lower, upper + 1);
    }
  }
  if (rows.isEmpty) return {};
  int cost(String variable) {
    final (low, high) = counts[variable]!;
    return low * high;
  }

  final variable = counts.keys.reduce((a, b) => cost(a) <= cost(b) ? a : b);
  if (cost(variable) + rows.length > 1024 || counts.length > 32) {
    throw const Inconclusive('Too many constraints. Split the calculation.');
  }
  final lower = <Linear>[], upper = <Linear>[], rest = <Linear>[];
  for (final row in rows) {
    final a = row.terms[variable];
    (a == null
            ? rest
            : a.isNegative
            ? lower
            : upper)
        .add(row);
  }
  for (final low in lower) {
    for (final high in upper) {
      rest.add(
        low.scaled(high.terms[variable]!) + high.scaled(-low.terms[variable]!),
      );
    }
  }
  final model = solve(rest);
  if (model == null) return null;

  // Reconstruct a witness, preferring small counterexamples near zero.
  model[variable] = BigInt.zero;
  BigInt? min, max;
  for (final low in lower) {
    final bound = -_floor(-low.evaluate(model), -low.terms[variable]!);
    if (min == null || bound > min) min = bound;
  }
  for (final high in upper) {
    final bound = _floor(-high.evaluate(model), high.terms[variable]!);
    if (max == null || bound < max) max = bound;
  }
  if (min != null && max != null && min > max) {
    throw const Inconclusive('Could not construct an integer witness.');
  }
  if (min != null && min > BigInt.zero) model[variable] = min;
  if (max != null && max < BigInt.zero) model[variable] = max;
  return model;
}
