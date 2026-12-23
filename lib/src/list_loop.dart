part of 'collections.dart';

/// Each completed iteration appends one element. Restrict the accumulator
/// to the add receiver and final return so it cannot escape into a helper.
final class _Loop(
  final String counter,
  final int first,
  final int length,
  final Map<String, Expression> locals,
  final Expression item,
) {
  static _Loop read(FunctionBody body) {
    Never reject(AstNode at) => unsupported(
      at.offset,
      'Use a fresh final list, one ascending for loop with one unconditional add, then return that list.',
    );
    if (body is! BlockFunctionBody) reject(body);
    final statements = body.block.statements;
    if (statements.length != 3) reject(body);
    final start = _local(statements.first);
    final loop = statements[1], end = statements.last;
    if (start == null ||
        start.value is! ListLiteral ||
        (start.value as ListLiteral).elements.isNotEmpty ||
        (start.value as ListLiteral).isConst ||
        loop is! ForStatement ||
        end is! ReturnStatement ||
        !_named(end.expression, start.key)) {
      reject(body);
    }
    final parts = loop.forLoopParts;
    if (parts is! ForPartsWithDeclarations ||
        parts.variables.variables.length != 1 ||
        parts.updaters.length != 1 ||
        parts.variables.isLate ||
        !{null, 'int'}.contains(parts.variables.type?.toSource())) {
      reject(parts);
    }
    final control = parts.variables.variables.single;
    final counter = control.name.lexeme;
    final first = _literal(control.initializer);
    final condition = parts.condition;
    final step = parts.updaters.single;
    if (first == null ||
        counter == start.key ||
        counter == '_' ||
        condition is! BinaryExpression ||
        !_named(condition.leftOperand, counter) ||
        !{'<', '<='}.contains(condition.operator.lexeme) ||
        !{'$counter++', '++$counter'}.contains(step.toSource())) {
      reject(parts);
    }
    final limit = _literal(condition.rightOperand);
    if (limit == null ||
        (condition.operator.lexeme == '<=' && limit == 0x7fffffffffffffff)) {
      reject(condition);
    }
    final after = limit + (condition.operator.lexeme == '<=' ? 1 : 0);
    final block = loop.body;
    final steps = block is Block ? block.statements : [block];
    if (steps.isEmpty) reject(block);
    final locals = <String, Expression>{};
    final guard = _NoWrites(start.key, counter);
    for (final statement in steps.take(steps.length - 1)) {
      final local = _local(statement);
      if (local == null ||
          local.key == counter ||
          local.key == start.key ||
          locals.containsKey(local.key)) {
        reject(statement);
      }
      local.value.accept(guard);
      locals[local.key] = local.value;
    }
    final add = steps.last;
    if (add is! ExpressionStatement) reject(add);
    final call = add.expression;
    if (call is! MethodInvocation ||
        invocationName(call) != '${start.key}.add' ||
        call.argumentList.arguments.length != 1) {
      reject(add);
    }
    final item = call.argumentList.arguments.single.argumentExpression;
    item.accept(guard);
    return _Loop(
      counter,
      first,
      after > first ? after - first : 0,
      locals,
      item,
    );
  }
}

MapEntry<String, Expression>? _local(Statement s) {
  if (s is! VariableDeclarationStatement) return null;
  final group = s.variables;
  if (group.isLate || !group.isFinal || group.variables.length != 1) {
    return null;
  }
  final v = group.variables.single;
  final value = v.initializer;
  return value == null || v.name.lexeme == '_'
      ? null
      : MapEntry(v.name.lexeme, value);
}

final class _NoWrites(final String output, final String counter)
    extends RecursiveAstVisitor<void> {
  Never _reject(AstNode node) => unsupported(
    node.offset,
    'Keep $output private and $counter unchanged inside the loop.',
  );

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == output) _reject(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) => _reject(node);
  @override
  void visitPatternAssignment(PatternAssignment node) => _reject(node);
  @override
  void visitPostfixExpression(PostfixExpression node) {
    if (node.operator.lexeme != '!') _reject(node);
    super.visitPostfixExpression(node);
  }

  @override
  void visitPrefixExpression(PrefixExpression node) {
    if ({'++', '--'}.contains(node.operator.lexeme)) _reject(node);
    super.visitPrefixExpression(node);
  }
}
