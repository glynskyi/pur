/// Result of checking one Dart source file.
final class ContractReport {
  /// Creates an immutable report.
  ContractReport(
    this.clauses,
    Iterable<ContractIssue> issues, {
    Iterable<String> contracts = const [],
  }) : issues = List.unmodifiableOf(issues),
       contracts = List.unmodifiableOf(contracts);

  /// Declaration names and rules, without file or line numbers.
  /// Only attached directives are listed. Check [passed] before baselining.
  final List<String> contracts;

  /// Number of marked clauses found, including invalid ones.
  final int clauses;

  /// Problems in source order. An unproved contract is an issue too.
  final List<ContractIssue> issues;

  /// True if every clause passed. Check [clauses] to detect an empty input.
  bool get passed => issues.isEmpty;
}

/// Concrete input for replaying a failed value or call-count contract.
/// An abstract induction state never qualifies as a counterexample.
final class Counterexample {
  /// [inputs] uses parameter names and optionally `this` for an extension.
  Counterexample({
    required this.declaration,
    required Map<String, Object> inputs,
    required this.expected,
    required this.actual,
    this.callback,
    this.relation = '==',
  }) : inputs = Map.unmodifiable(inputs);

  /// Function or qualified method name.
  final String declaration;

  /// Integer, boolean and list arguments at the declaration boundary.
  final Map<String, Object> inputs;

  /// Required return value or call count at this input.
  final int expected;

  /// Return value or call count derived from the implementation.
  final int actual;

  /// Tracked callback for a call-count contract.
  final String? callback;

  /// Comparison between the observed value and the required bound.
  final String relation;

  /// Encodes the witness without embedding executable code.
  Map<String, Object> toJson() => {
    'declaration': declaration,
    'inputs': inputs,
    'expected': expected,
    'actual': actual,
    'callback': ?callback,
    if (relation != '==') 'relation': relation,
  };
}

/// A failed or unsupported contract, located in the original file.
final class const ContractIssue({
  /// Source path supplied to the checker.
  required final String path,

  /// One-based line number.
  required final int line,

  /// One-based column number.
  required final int column,

  /// Machine-readable diagnostic name.
  required final String code,

  /// Explanation with a counterexample when available.
  required final String message,

  /// A concrete witness when the verifier can reconstruct one.
  final Counterexample? counterexample,
}) {
  /// Converts the issue to a JSON-compatible map.
  Map<String, Object> toJson() => {
    'path': path,
    'line': line,
    'column': column,
    'code': code,
    'message': message,
    'counterexample': ?counterexample?.toJson(),
  };

  @override
  String toString() => '$path:$line:$column [$code] $message';
}
