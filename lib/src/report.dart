/// Result of checking one Dart source file.
final class ContractReport {
  /// Creates an immutable report.
  ContractReport(
    this.clauses,
    Iterable<ContractIssue> issues, {
    Iterable<String> contracts = const [],
    Iterable<SortProof> sortProofs = const [],
    Iterable<LoopProof> loopProofs = const [],
  }) : issues = List.unmodifiableOf(issues),
       contracts = List.unmodifiableOf(contracts),
       sortProofs = List.unmodifiableOf(sortProofs),
       loopProofs = List.unmodifiableOf(loopProofs);

  /// Checked user invariants and termination measures in source order.
  final List<LoopProof> loopProofs;

  /// Successfully discharged sorting contracts, including the rule used.
  final List<SortProof> sortProofs;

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

/// A loop checked by induction over an arbitrary number of iterations.
final class LoopProof {
  /// Records a loop after all obligations in its declaration succeed.
  LoopProof({
    required this.declaration,
    required this.loop,
    required Iterable<String> invariants,
    required this.decreases,
    required this.inferred,
  }) : invariants = List.unmodifiableOf(invariants);

  /// Qualified name of the enclosing function.
  final String declaration;

  /// One-based loop number in source order within that function.
  final int loop;

  /// Facts checked initially and after each continuing path.
  final List<String> invariants;

  /// Integer measure that strictly decreases on every back edge.
  final String decreases;

  /// Whether Pur derived the measure from the loop guard.
  final bool inferred;

  /// Machine-readable evidence for the CLI and builder.
  Map<String, Object> toJson() => {
    'declaration': declaration,
    'loop': loop,
    'invariants': invariants,
    'decreases': decreases,
    'inferred': inferred,
  };
}

/// Evidence for one sorted permutation of a list parameter.
final class SortProof {
  /// Records a verified contract and its proof rule.
  const SortProof({
    required this.declaration,
    required this.input,
    required this.rule,
    required this.inPlace,
    required this.stable,
    required this.descending,
  });

  /// Qualified function name.
  final String declaration;

  /// List at entry, before any writes.
  final String input;

  /// Induction rule or library contract used by the verifier.
  final String rule;

  /// The function sorts the parameter itself. Otherwise it returns a copy.
  final bool inPlace;

  /// Preservation of equal-key order was requested and proved.
  final bool stable;

  /// The contract reverses the order of unequal keys.
  final bool descending;

  /// Whether this proof relies on the SDK sorting contract.
  bool get usesSdkSort => rule == 'indexed' || rule == 'listSort';

  /// Machine-readable evidence for the CLI and builder.
  Map<String, Object> toJson() => {
    'declaration': declaration,
    'input': input,
    'rule': rule,
    'inPlace': inPlace,
    'stable': stable,
    'descending': descending,
    'usesSdkSort': usesSdkSort,
  };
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
