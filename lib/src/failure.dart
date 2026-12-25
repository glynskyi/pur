part of 'sequence.dart';

// Each operation is recorded while checking the normal path. Its route
// contains only the links on the stack at this point, never sibling calls.
typedef _Operation = ({
  String name,
  MethodInvocation invocation,
  bool awaited,
  List<SequenceLink> route,
});

final _failureRule = RegExp('^($callPath) -> (.+)\$');

bool isFailureRule(Clause clause) => _failureRule.hasMatch(clause.text);

bool _onlyRethrow(CatchClause handler) =>
    handler.body.statements.length == 1 &&
    handler.body.statements.single is ExpressionStatement &&
    (handler.body.statements.single as ExpressionStatement).expression
        is RethrowExpression;

// Called after Sequence.check, which checks that the try is terminal and
// rejects finally. Only an early type guard may precede the protected block.
// Inside a helper the only transparent handler is a direct rethrow.
List<Statement> _normalStatements(
  BlockFunctionBody body,
  Sequence sequence, {
  required bool forwarding,
}) {
  final statements = body.block.statements;
  if (!sequence._inTry) return statements;
  final attempt = statements.last as TryStatement;
  for (final stmt in statements.take(statements.length - 1)) {
    if (!forwarding &&
        stmt is IfStatement &&
        stmt.caseClause == null &&
        stmt.elseStatement == null &&
        stmt.expression is IsExpression &&
        (stmt.expression as IsExpression).expression is SimpleIdentifier &&
        stmt.thenStatement is ReturnStatement &&
        (stmt.thenStatement as ReturnStatement).expression == null) {
      continue;
    }
    unsupported(
      stmt.offset,
      'Only a type guard with an empty return may precede the root try.',
    );
  }
  final handler = attempt.catchClauses.singleOrNull;
  if (handler == null || handler.exceptionType != null) {
    unsupported(
      attempt.offset,
      'Use one untyped catch for a composed failure path.',
    );
  }
  if (forwarding && !_onlyRethrow(handler)) {
    throw Problem(
      handler.offset,
      'intercepted_error',
      'This helper intercepts the failure. Propagate it or check the recovery at this boundary.',
    );
  }
  return attempt.body.statements;
}

/// Check the suffix taken if the selected leaf throws or its Future fails.
/// Earlier operations have completed normally. Every intermediate caller
/// directly awaits its child, and every intervening handler is transparent.
FailureProof checkFailure(
  AnnotatedNode node,
  Clause clause,
  ProofSources files,
) {
  final match = _failureRule.firstMatch(clause.text)!;
  final source = match[1]!, outcome = match[2]!;
  final proc = _procedure(node);
  final expansion = _Expansion(files);
  expansion.visit(proc, {});
  final trace = expansion.operations;
  final sites = trace.indexed.where((e) => e.$2.name == source);
  final selected = sites.singleOrNull;
  if (selected == null || !selected.$2.awaited) {
    throw Problem(
      clause.offset,
      'failure_source',
      '${proc.name}: expected one directly awaited $source in the expanded sequence. '
          'Found ${sites.length} matching operations. Check awaits, imports and bindings.',
    );
  }
  final (index, site) = selected;
  final body = proc.body as BlockFunctionBody;
  final last = body.block.statements.lastOrNull;
  final handler = last is TryStatement ? last.catchClauses.single : null;
  _checkOutcome(proc, clause, handler, outcome);
  int line(AstNode n) =>
      files.file(n).lineInfo.getLocation(n.offset).lineNumber;
  return FailureProof(
    declaration: proc.name,
    source: source,
    sourceUri: files.uri(site.invocation),
    sourceLine: line(site.invocation),
    calls: site.route,
    outcome: outcome,
    handlerLine: handler == null ? null : line(handler),
    before: trace.take(index).map((e) => e.name),
    skipped: trace.skip(index + 1).map((e) => e.name),
  );
}

void _checkOutcome(
  _Procedure proc,
  Clause clause,
  CatchClause? handler,
  String outcome,
) {
  Never wrong(String reason, [int? at]) => throw Problem(
    at ?? handler?.offset ?? clause.offset,
    'handler_failed',
    '${proc.name}: expected "$outcome". $reason',
  );

  if (handler == null) {
    if (outcome != 'rethrow') wrong('The error escapes without a handler.');
    return;
  }
  final actions = handler.body.statements;
  if (outcome == 'none') {
    if (actions.isNotEmpty) wrong('Expected an empty handler.');
    return;
  }
  final expected = outcome.split('->').map((s) => s.trim()).toList();
  if (actions.length != expected.length) {
    wrong('Found ${actions.length} handler statements.');
  }

  // Alpha-rename the catch parameters. An unrelated outer variable named
  // error must never stand in for the object caught by this handler.
  final error = handler.exceptionParameter?.name.lexeme;
  final stack = handler.stackTraceParameter?.name.lexeme;
  final actualScope = _Scope({
    if (error != null && error != '_') error: '#error',
    if (stack != null && stack != '_') stack: '#stack',
  }, 0);
  final specScope = _Scope({'error': '#error', 'stack': '#stack'}, 0);
  for (final (i, action) in actions.indexed) {
    final text = expected[i];
    final (kind, expression) = switch (action) {
      ExpressionStatement(expression: RethrowExpression()) => ('rethrow', null),
      ExpressionStatement(expression: ThrowExpression(:final expression)) => (
        'throw ',
        expression,
      ),
      ReturnStatement(:final expression) => ('return ', expression),
      ExpressionStatement(:final expression) => ('', expression),
      _ => wrong('Use direct handler actions.', action.offset),
    };
    if (kind.isNotEmpty && i + 1 != actions.length) {
      wrong('A terminal action must be last.', action.offset);
    }
    final expectedKind = switch (text) {
      'rethrow' => 'rethrow',
      _ when text.startsWith('return ') => 'return ',
      _ when text.startsWith('throw ') => 'throw ',
      _ => '',
    };
    if (kind == 'rethrow' && text == kind) continue;
    if (expression == null || expectedKind != kind) {
      wrong('Unexpected handler exit.', action.offset);
    }
    final contract = _callPattern(text.substring(kind.length), clause.offset);
    final actual = _unwrap(expression);
    if (actual is! MethodInvocation ||
        !_validPattern(actual, sequence: true, root: true) ||
        specScope.term(contract, clause.offset, endpoint: true) !=
            actualScope.term(actual, action.offset, endpoint: true)) {
      wrong(
        'Check the action and the identity of error and stack.',
        action.offset,
      );
    }
  }
}
