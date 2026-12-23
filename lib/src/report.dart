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
}) {
  /// Converts the issue to a JSON-compatible map.
  Map<String, Object> toJson() => {
    'path': path,
    'line': line,
    'column': column,
    'code': code,
    'message': message,
  };

  @override
  String toString() => '$path:$line:$column [$code] $message';
}
