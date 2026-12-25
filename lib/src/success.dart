part of 'sequence.dart';

final _successRule = RegExp(
  r'^([a-zA-Z_$][\w$]*) from (' +
      callPath +
      r')(?: via ([a-zA-Z_$][\w$]*\.[a-zA-Z_$][\w$]*))? when (.+)$',
);
final _constructorName = RegExp(r'^_?[A-Z][\w$]*$');

int _line(ProofSources files, AstNode n) =>
    files.file(n).lineInfo.getLocation(n.offset).lineNumber;

/// Establish a necessary condition, not a promise of eventual success.
/// The guard path must itself have a model. An impossible path would prove
/// every success condition, including mutually contradictory ones.
SuccessProof checkSuccess(
  AnnotatedNode node,
  Clause clause,
  ProofSources files,
  Decisions decisions,
) {
  final rule = _successRule.firstMatch(clause.text);
  final condition = rule == null ? null : parseContractExpression(rule[4]!);
  if (rule == null ||
      condition == null ||
      !_constructorName.hasMatch(rule[1]!)) {
    throw Problem(
      clause.offset,
      'invalid_contract',
      'Use @success Saved from api.save when reply.accepted.',
    );
  }
  final variant = rule[1]!, source = rule[2]!, via = rule[3];
  final root = _procedure(node);
  final expansion = _Expansion(files);
  expansion.visit(root, {});
  final trace = expansion.operations;
  final site = trace.indexed.where((e) => e.$2.name == source).singleOrNull;
  if (site == null || !site.$2.awaited) {
    throw Problem(
      clause.offset,
      'success_source',
      '${root.name}: expected one directly awaited $source. Check the sequence and dispatch bindings.',
    );
  }
  final (index, operation) = site;
  final publication = _publication(root, variant);
  if (trace.last.invocation != publication ||
      index >= trace.length - 1 ||
      trace.last.route.isNotEmpty) {
    throw Problem(
      clause.offset,
      'success_outcome',
      '${root.name}: publish $variant directly after awaiting $source.',
    );
  }

  final proof = _ReplyLogic(files, clause, index, via);
  for (final check in expansion.validations) {
    if (check.before <= index || check.before >= trace.length) continue;
    proof.add(check);
  }
  if (via != null && !proof.usedGetter) {
    throw Problem(
      clause.offset,
      'success_getter',
      'Expected a direct read of $via on the reply from $source.',
    );
  }
  final goal = proof.goal(condition);
  if (logic.solveFacts(decisions, [goal.not]) == null) {
    throw Problem(
      clause.offset,
      'invalid_contract',
      'The reply condition is always true.',
    );
  }
  if (logic.solveFacts(decisions, proof.facts) == null) {
    throw Problem(
      clause.offset,
      'success_unreachable',
      '${root.name}: the reply checks contradict each other. No modeled success path.',
    );
  }
  final witness = logic.solveFacts(decisions, [...proof.facts, goal.not]);
  if (witness != null) {
    final reply = proof.explain(witness);
    final values = reply.entries.map((e) => '${e.key}=${e.value}').join(', ');
    throw Problem(
      clause.offset,
      'success_unproved',
      '${root.name}: $variant does not require "${rule[4]}" after $source '
          'at ${files.location(operation.invocation, operation.invocation.offset)}. '
          'Possible reply: $values.',
      null,
      reply,
    );
  }
  return SuccessProof(
    declaration: root.name,
    source: source,
    sourceUri: files.uri(operation.invocation),
    sourceLine: _line(files, operation.invocation),
    outcome:
        '${publication.parent is ReturnStatement ? "return" : "emit"} $variant',
    outcomeLine: _line(files, publication),
    condition: rule[4]!,
    via: via,
    calls: operation.route,
    checks: proof.checks,
  );
}

// Require one syntactic publication, at the end of the normal path. Count
// occurrences in the whole root, including the catch and nested callbacks.
// Other emits/returns must construct distinct variants directly. An alias,
// an unclassified expression or a forwarded emitter could bypass the guard.
MethodInvocation _publication(_Procedure proc, String variant) {
  final body = proc.body as BlockFunctionBody;
  Never wrong(int at) => throw Problem(
    at,
    'success_outcome',
    '${proc.name}: require exactly one final emit($variant(...)) or return $variant(...). '
        'Use direct, distinct variants on all other exits.',
  );
  final last = body.block.statements.lastOrNull;
  final normal = last is TryStatement ? last.body.statements.lastOrNull : last;
  final expr = switch (normal) {
    ReturnStatement(:final expression) => expression,
    ExpressionStatement(:final expression) => expression,
    _ => null,
  };
  if (expr is! MethodInvocation) wrong(body.offset);
  String? constructor(Expression? value) {
    if (value == null) return null;
    final name = invocationName(_unwrap(value));
    return name != null && _constructorName.hasMatch(name) ? name : null;
  }

  String? emitted(Expression e) {
    if (e is! MethodInvocation || invocationName(e) != 'emit') return null;
    return constructor(
      e.argumentList.arguments.singleOrNull?.argumentExpression,
    );
  }

  final returning = normal is ReturnStatement;
  if ((returning ? constructor(expr) : emitted(expr)) != variant) {
    wrong(expr.offset);
  }
  var uses = 0;
  for (var t = body.beginToken; t != body.endToken; t = t.next!) {
    if (t.lexeme == variant) uses++;
  }
  if (uses != 1) wrong(body.offset);
  body.accept(
    _Publications(
      (node) {
        final parent = node.parent;
        if (parent is! MethodInvocation ||
            parent.methodName != node ||
            parent.parent is! ExpressionStatement ||
            emitted(parent) == null) {
          wrong(node.offset);
        }
      },
      (stmt) {
        if (stmt.expression != null && constructor(stmt.expression) == null) {
          wrong(stmt.offset);
        }
      },
    ),
  );
  return expr;
}

final class _Publications(
  final void Function(SimpleIdentifier) emit,
  final void Function(ReturnStatement) exit,
) extends RecursiveAstVisitor<void> {
  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == 'emit') emit(node);
    super.visitSimpleIdentifier(node);
  }

  @override
  void visitReturnStatement(ReturnStatement node) {
    exit(node);
    super.visitReturnStatement(node);
  }
}
