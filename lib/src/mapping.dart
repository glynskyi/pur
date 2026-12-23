part of 'sequence.dart';

bool returnsSwitch(FunctionBody body) {
  final result = directReturn(body);
  return result != null && _unwrap(result) is SwitchExpression;
}

/// Check the result of an explicit type branch. This does not establish
/// that the caller reaches that branch or resolve subtyping across files.
void checkMapping(
  AnnotatedNode node,
  String name,
  Clause clause,
  FormalParameterList? parameters,
  FunctionBody body,
) {
  final (:type, :output) = readCase(clause);
  final expected = parseContractExpression(output);
  final resultType = switch (node) {
    MethodDeclaration(:final returnType) ||
    FunctionDeclaration(:final returnType) => returnType,
    _ => null,
  };
  final owner =
      resultType is NamedType &&
          resultType.importPrefix == null &&
          resultType.typeArguments == null
      ? resultType.name.lexeme
      : null;
  final member = owner == null ? null : memberOf(expected, owner);
  final constant = member != null || expected is SimpleStringLiteral;
  if (expected == null ||
      (!constant &&
          (_arguments(expected) == null || !_validPattern(expected)))) {
    throw Problem(
      clause.offset,
      'invalid_contract',
      'Expected a direct call, a string literal or a member of the declared return type.',
    );
  }
  if (body.isAsynchronous || body.isGenerator) {
    unsupported(body.offset, 'Use a synchronous type branch.');
  }

  final expression = directReturn(body);
  final selection = expression == null ? null : _unwrap(expression);
  final fields = <String>{};
  String? row;
  final Expression branch;
  if (selection is SwitchExpression) {
    branch = _switchArm(name, selection, type, fields);
  } else if (selection is MethodInvocation &&
      const {'when', 'maybeWhen'}.contains(selection.methodName.name)) {
    (row, branch) = _decoder(name, parameters, selection, type);
  } else if (constant) {
    branch = _typeGuard(name, body, parameters, selection, type);
  } else {
    unsupported(body.offset, '$name: return a switch expression directly.');
  }
  if (!constant && row == null) {
    for (final reference in _references(expected)) {
      if (reference != '_' && !fields.contains(reference)) {
        throw Problem(
          branch.offset,
          'mapping_failed',
          '$name: $type must bind the "$reference" field in its pattern.',
        );
      }
    }
  }

  void check(Expression expression) {
    final value = _unwrap(expression);
    if (value is ConditionalExpression) {
      check(value.thenExpression);
      check(value.elseExpression);
      return;
    }
    final matches = member != null
        ? memberOf(value, owner!) == member
        : _match(expected, value, const {}, row);
    if (!matches) {
      final reason = value is NullLiteral
          ? ' Found null.'
          : constant
          ? ' Found ${value.toSource()}.'
          : '';
      throw Problem(
        value.offset,
        'mapping_failed',
        '$name: every $type arm result must match $output.$reason',
      );
    }
  }

  check(branch);
}

Expression _switchArm(
  String name,
  SwitchExpression selection,
  String type,
  Set<String> fields,
) {
  SwitchExpressionCase? found;
  for (final arm in selection.cases) {
    final pattern = arm.guardedPattern.pattern;
    if (pattern is! ObjectPattern || pattern.type.toSource() != type) continue;
    if (arm.guardedPattern.whenClause != null || found != null) {
      unsupported(arm.offset, '$name: use a single unguarded $type arm.');
    }
    found = arm;
    for (final field in pattern.fields) {
      final binding = field.pattern;
      if (binding is! DeclaredVariablePattern ||
          field.effectiveName != binding.name.lexeme ||
          !fields.add(binding.name.lexeme)) {
        unsupported(
          field.offset,
          '$name: bind each $type field under its own name.',
        );
      }
    }
  }
  if (found == null) {
    throw Problem(
      selection.offset,
      'mapping_failed',
      '$name: missing $type() arm.',
    );
  }
  return found.expression;
}

/// A single, positive type test at entry, with no preceding work or
/// shadowed locals. The unselected path is outside this case contract.
Expression _typeGuard(
  String name,
  FunctionBody body,
  FormalParameterList? parameters,
  Expression? selection,
  String type,
) {
  final input = parameters?.parameters.singleOrNull?.name?.lexeme;
  Expression? condition;
  Expression? result;
  if (selection is ConditionalExpression) {
    condition = selection.condition;
    result = selection.thenExpression;
  } else if (body is BlockFunctionBody) {
    final first = body.block.statements.firstOrNull;
    if (first is IfStatement && first.caseClause == null) {
      condition = first.expression;
      result = switch (first.thenStatement) {
        ReturnStatement(:final expression) ||
        Block(statements: [ReturnStatement(:final expression)]) => expression,
        _ => null,
      };
    }
  }
  final test = condition == null ? null : _unwrap(condition);
  if (input == null ||
      input == '_' ||
      result == null ||
      test is! IsExpression ||
      test.notOperator != null ||
      test.expression is! SimpleIdentifier ||
      test.expression.toSource() != input) {
    unsupported(
      body.offset,
      '$name: return a switch or start with a direct "input is $type" test on the only parameter.',
    );
  }
  if (test.type.toSource() != type) {
    throw Problem(
      test.type.offset,
      'mapping_failed',
      '$name: expected "$input is $type", found "${test.toSource()}".',
    );
  }
  return result;
}

/// Generated union decoders dispatch a named callback with one payload.
/// Its formal can be renamed. Only fields of that payload match the rule.
(String, Expression) _decoder(
  String name,
  FormalParameterList? parameters,
  MethodInvocation call,
  String type,
) {
  final input = parameters?.parameters.singleOrNull?.name?.lexeme;
  if (input == null ||
      input == '_' ||
      call.target is! SimpleIdentifier ||
      call.target!.toSource() != input ||
      call.isNullAware ||
      call.isCascaded ||
      type == 'orElse') {
    unsupported(
      call.offset,
      'Use when or maybeWhen on the only parameter and name a specific case.',
    );
  }
  final matches = call.argumentList.arguments.whereType<NamedArgument>().where(
    (a) => a.name.lexeme == type,
  );
  if (matches.isEmpty) {
    throw Problem(
      call.offset,
      'mapping_failed',
      '$name: missing $type callback.',
    );
  }
  final callback = matches.singleOrNull?.argumentExpression;
  if (callback is FunctionExpression &&
      !callback.body.isAsynchronous &&
      !callback.body.isGenerator) {
    final param = callback.parameters?.parameters.singleOrNull;
    final row = param?.name?.lexeme;
    final value = directReturn(callback.body);
    if (row != null &&
        row != '_' &&
        param!.isRequiredPositional &&
        value != null) {
      return (row, value);
    }
  }
  unsupported(
    call.offset,
    'Use one synchronous $type callback with one payload and a direct return.',
  );
}
