part of 'sequence.dart';

/// In a sequence argument, (rows) => rows.contains(item) is a predicate
/// over the actual argument. Other callbacks have no contract semantics.
SimpleIdentifier? _requiredItem(Expression pattern) {
  if (pattern is! FunctionExpression ||
      pattern.typeParameters != null ||
      pattern.body is! ExpressionFunctionBody ||
      pattern.body.isAsynchronous) {
    return null;
  }
  final input = pattern.parameters?.parameters.singleOrNull;
  final id = input?.name?.lexeme;
  final call = directReturn(pattern.body);
  if (input == null ||
      !input.isRequiredPositional ||
      input.type != null ||
      id == null ||
      id == '_' ||
      call is! MethodInvocation ||
      invocationName(call) != '$id.contains' ||
      call.typeArguments != null) {
    return null;
  }
  final value = call.argumentList.arguments.singleOrNull;
  return value is SimpleIdentifier && value.name != id && value.name != '_'
      ? value
      : null;
}

bool _containsItem(
  Expression actual,
  SimpleIdentifier item,
  _Bindings bindings,
) {
  final list = actual is SimpleIdentifier ? _batch(actual) : actual;
  final source = bindings[item.name];
  if (list is ListLiteral) {
    for (final element in list.elements.whereType<Expression>()) {
      final value = _unwrap(element);
      if (value is! SimpleIdentifier) continue;
      if (source != null) {
        if (_refersTo(value, source)) return true;
      } else if (item.name == value.name && _local(value) == null) {
        final owner = value.thisOrAncestorOfType<FunctionBody>()?.parent;
        final params = switch (owner) {
          MethodDeclaration(:final parameters) ||
          FunctionExpression(:final parameters) => parameters,
          _ => null,
        };
        if (params?.parameters.any((p) => p.name?.lexeme == item.name) ==
            true) {
          return true;
        }
      }
    }
    throw Problem(
      list.offset,
      'argument_mismatch',
      'The list must include ${item.name} as an unconditional element. Spreads and conditional elements may contribute nothing.',
    );
  }
  if (list case MethodInvocation(
    methodName: SimpleIdentifier(name: 'toList'),
    target: MethodInvocation(
      methodName: SimpleIdentifier(name: 'map'),
      target: final input?,
    ),
  )) {
    throw Problem(
      list.offset,
      'argument_mismatch',
      'When ${input.toSource()} is empty, map produces an empty list. Include ${item.name} even if there is no previous entry.',
    );
  }
  unsupported(
    list.offset,
    'Use a list literal containing ${item.name} directly or in the preceding final local.',
  );
}

/// Follow an eager final list only into its immediate consumer. A final
/// binding alone does not stop clear(), removal or a second alias.
Expression _batch(SimpleIdentifier use) {
  final v = _local(use);
  final declaration = v?.parent?.parent;
  final statement = use.thisOrAncestorOfType<Statement>();
  if (v != null &&
      _immutable(v) &&
      v.initializer != null &&
      declaration is VariableDeclarationStatement &&
      declaration.variables.variables.length == 1 &&
      statement != null &&
      statement.parent == declaration.parent &&
      declaration.parent is Block) {
    final block = declaration.parent as Block;
    final index = block.statements.indexOf(statement);
    if (index > 0 && block.statements[index - 1] == declaration) {
      final uses = _BatchUses(use.name);
      statement.accept(uses);
      if (uses.count == 1) return _unwrap(v.initializer!);
    }
  }
  unsupported(
    use.offset,
    'Pass ${use.name} once, directly after its final declaration, or inline the list literal.',
  );
}

final class _BatchUses(final String name) extends RecursiveAstVisitor<void> {
  int count = 0;
  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == name) count++;
  }
}
