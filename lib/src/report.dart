/// Result of checking one Dart source file.
final class ContractReport {
  /// Creates an immutable report.
  ContractReport(
    this.clauses,
    Iterable<ContractIssue> issues, {
    Iterable<String> contracts = const [],
    Iterable<SortProof> sortProofs = const [],
    Iterable<LoopProof> loopProofs = const [],
    Iterable<ListStateProof> listProofs = const [],
    Iterable<CallProof> callProofs = const [],
    Iterable<SequenceProof> sequenceProofs = const [],
    Iterable<FailureProof> failureProofs = const [],
    Iterable<SuccessProof> successProofs = const [],
  }) : issues = List.unmodifiableOf(issues),
       contracts = List.unmodifiableOf(contracts),
       sortProofs = List.unmodifiableOf(sortProofs),
       loopProofs = List.unmodifiableOf(loopProofs),
       listProofs = List.unmodifiableOf(listProofs),
       callProofs = List.unmodifiableOf(callProofs),
       sequenceProofs = List.unmodifiableOf(sequenceProofs),
       failureProofs = List.unmodifiableOf(failureProofs),
       successProofs = List.unmodifiableOf(successProofs);

  /// Necessary conditions established before emitting or returning success.
  final List<SuccessProof> successProofs;

  /// Conditional traces for failures at named awaits.
  final List<FailureProof> failureProofs;

  /// Successful expanded asynchronous workflows rooted in this file.
  final List<SequenceProof> sequenceProofs;

  /// Direct calls justified by a checked contract in a loop or list proof.
  final List<CallProof> callProofs;

  /// List state contracts checked against a function-entry snapshot.
  final List<ListStateProof> listProofs;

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

/// A checked implication from publication of a variant to a reply condition.
final class SuccessProof {
  /// Captures the selected operation, guards and explicit dispatch choices.
  SuccessProof({
    required this.declaration,
    required this.source,
    required this.sourceUri,
    required this.sourceLine,
    required this.outcome,
    required this.outcomeLine,
    required this.condition,
    required this.via,
    required Iterable<SequenceLink> calls,
    required Iterable<ReplyCheck> checks,
  }) : calls = List.unmodifiableOf(calls),
       checks = List.unmodifiableOf(checks);

  /// Procedure with the success contract.
  final String declaration;

  /// Unique awaited operation selected by the contract.
  final String source;

  /// File containing the selected call.
  final String sourceUri;

  /// One-based line number of the call.
  final int sourceLine;

  /// Publication form and variant, for example `emit Saved` or `return Saved`.
  final String outcome;

  /// One-based line number of the publication in the root file.
  final int outcomeLine;

  /// Required predicate over the selected reply.
  final String condition;

  /// Named extension getter assumed to handle reads, if specified.
  final String? via;

  /// Checked calls leading to the selected operation.
  final List<SequenceLink> calls;

  /// Conditions imposed by the implementation on the way to success.
  final List<ReplyCheck> checks;

  /// Machine-readable proof for the CLI and builder.
  Map<String, Object> toJson() => {
    'declaration': declaration,
    'source': source,
    'sourceUri': sourceUri,
    'sourceLine': sourceLine,
    'outcome': outcome,
    'outcomeLine': outcomeLine,
    'condition': condition,
    'via': ?via,
    'calls': calls.map((c) => c.toJson()).toList(),
    'checks': checks.map((c) => c.toJson()).toList(),
  };
}

/// One guard or non-null assertion traversed on a success path.
final class const ReplyCheck({
  /// Library containing this check.
  required final String uri,

  /// One-based source line.
  required final int line,

  /// Condition required to continue past this check.
  required final String condition,
}) {
  /// Encodes the guard location and condition for replay.
  Map<String, Object> toJson() => {
    'uri': uri,
    'line': line,
    'condition': condition,
  };
}

/// What happens if a particular awaited operation fails.
///
/// [before] and [skipped] list the surrounding normal-path operations.
/// [calls] is the path to this source, excluding sibling calls.
final class FailureProof {
  /// Stores a checked exceptional path and its dispatch assumptions.
  FailureProof({
    required this.declaration,
    required this.source,
    required this.sourceUri,
    required this.sourceLine,
    required this.outcome,
    required this.handlerLine,
    required Iterable<String> before,
    required Iterable<String> skipped,
    required Iterable<SequenceLink> calls,
  }) : before = List.unmodifiableOf(before),
       skipped = List.unmodifiableOf(skipped),
       calls = List.unmodifiableOf(calls);

  /// Declaration with the failure contract.
  final String declaration;

  /// Unique awaited operation selected by the contract.
  final String source;

  /// File containing the selected await.
  final String sourceUri;

  /// One-based line number of the operation.
  final int sourceLine;

  /// Checked handler actions, or `rethrow` for propagation.
  final String outcome;

  /// One-based catch line in the root file, absent for implicit propagation.
  final int? handlerLine;

  /// Earlier normal-path calls, in order.
  final List<String> before;

  /// Normal-path calls bypassed by this error.
  final List<String> skipped;

  /// Checked calls leading to the source.
  final List<SequenceLink> calls;

  /// Encodes the conditional trace in a JSON report.
  Map<String, Object> toJson() => {
    'declaration': declaration,
    'source': source,
    'sourceUri': sourceUri,
    'sourceLine': sourceLine,
    'outcome': outcome,
    'handlerLine': ?handlerLine,
    'before': before,
    'skipped': skipped,
    'calls': calls.map((c) => c.toJson()).toList(),
  };
}

/// A verified expansion of direct, awaited workflow calls.
final class SequenceProof {
  /// Stores the checked events and their source dependencies.
  SequenceProof({
    required this.declaration,
    required Iterable<String> steps,
    required Iterable<SequenceLink> calls,
  }) : steps = List.unmodifiableOf(steps),
       calls = List.unmodifiableOf(calls);

  /// Qualified root declaration.
  final String declaration;

  /// Checked effects in order, using the root contract's names.
  final List<String> steps;

  /// Direct and nested calls, in expansion order.
  final List<SequenceLink> calls;

  /// Machine-readable workflow evidence.
  Map<String, Object> toJson() => {
    'declaration': declaration,
    'steps': steps,
    'calls': calls.map((c) => c.toJson()).toList(),
  };
}

/// One dependency in a composed sequence proof.
final class const SequenceLink({
  /// Name of the caller.
  required final String caller,

  /// File containing this invocation.
  required final String callerUri,

  /// One-based line number of the invocation.
  required final int line,

  /// Name of the verified body.
  required final String callee,

  /// File containing the implementation.
  required final String calleeUri,

  /// Interface method when dispatch depends on an explicit implementation binding.
  final String? via,
}) {
  /// Encodes the call site and any dispatch assumption.
  Map<String, Object> toJson() => {
    'caller': caller,
    'callerUri': callerUri,
    'line': line,
    'callee': callee,
    'calleeUri': calleeUri,
    'via': ?via,
  };
}

/// One source call checked on every path reaching it in a completed proof.
final class const CallProof({
  /// Qualified name of the declaration containing the call.
  required final String caller,

  /// Qualified name of the independently verified function.
  required final String callee,

  /// Canonical target URI for a cross-file proof.
  final String? calleeUri,

  /// One-based line number of the invocation.
  required final int line,

  /// One-based column number of the invocation.
  required final int column,

  /// Number of preconditions established by the caller.
  required final int requires,

  /// Number of postconditions supplied by the callee.
  required final int ensures,
}) {
  /// Machine-readable evidence for the CLI and builder.
  Map<String, Object> toJson() => {
    'caller': caller,
    'callee': callee,
    'calleeUri': ?calleeUri,
    'line': line,
    'column': column,
    'requires': requires,
    'ensures': ensures,
  };
}

/// A checked in-place list contract for a single list parameter.
final class ListStateProof {
  /// Only completed proofs are recorded.
  ListStateProof({
    required this.declaration,
    required this.input,
    required this.permutation,
    required Iterable<String> operations,
  }) : operations = List.unmodifiableOf(operations);

  /// Qualified name of the enclosing declaration.
  final String declaration;

  /// Name of the list parameter at function entry.
  final String input;

  /// Whether an explicit postcondition guarantees occurrence preservation.
  final bool permutation;

  /// Distinct list operations checked here and in verified helpers.
  final List<String> operations;

  /// Whether the program uses length-changing core list operations.
  bool get requiresGrowable =>
      operations.any((op) => op == 'removeAt' || op == 'insert');

  /// Evidence and list assumptions for the CLI and builder.
  Map<String, Object> toJson() => {
    'declaration': declaration,
    'input': input,
    'permutation': permutation,
    'operations': operations,
    'requiresGrowable': requiresGrowable,
  };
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

  /// A symbolic reply that violates a success condition. Each key is a
  /// reply path. Values are decimal integers, true, false, null or present
  /// encoded as strings. This is a partial model, not an actual wire payload.
  final Map<String, String>? reply,
}) {
  /// Converts the issue to a JSON-compatible map.
  Map<String, Object> toJson() => {
    'path': path,
    'line': line,
    'column': column,
    'code': code,
    'message': message,
    'counterexample': ?counterexample?.toJson(),
    'reply': ?reply,
  };

  @override
  String toString() => '$path:$line:$column [$code] $message';
}
