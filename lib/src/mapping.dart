part of 'sequence.dart';

final _caseRule = RegExp('^case ($callPath)\\(\\)\\s*=>\\s*(.+)\$');

/// Check a single switch arm. The rule starts at the selected arm, without
/// inferring subtype relationships or claiming a caller selects that arm.
void checkMapping(String name, Clause clause, FunctionBody body) {
  final rule = _caseRule.firstMatch(clause.text);
  if (rule == null) {
    throw Problem(
      clause.offset,
      'invalid_contract',
      'Use @ensures case Input() => Output(field).',
    );
  }
  final type = rule[1]!;
  final expected = _callPattern(rule[2]!, clause.offset, mapping: true);
  final expression = switch (body) {
    ExpressionFunctionBody(:final expression) => expression,
    BlockFunctionBody(
      block: Block(statements: [ReturnStatement(:final expression)]),
    ) =>
      expression,
    _ => null,
  };
  if (body.isAsynchronous ||
      body.isGenerator ||
      expression == null ||
      _unwrap(expression) is! SwitchExpression) {
    unsupported(body.offset, '$name: return a switch expression directly.');
  }
  final selection = _unwrap(expression) as SwitchExpression;
  SwitchExpressionCase? found;
  final fields = <String>{};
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
  for (final reference in _references(expected)) {
    if (reference != '_' && !fields.contains(reference)) {
      throw Problem(
        found.offset,
        'mapping_failed',
        '$name: $type must bind the "$reference" field in its pattern.',
      );
    }
  }
  void check(Expression expression) {
    final value = _unwrap(expression);
    if (value is ConditionalExpression) {
      check(value.thenExpression);
      check(value.elseExpression);
    } else if (!_match(expected, value, const {})) {
      final reason = value is NullLiteral ? ' Found null.' : '';
      throw Problem(
        value.offset,
        'mapping_failed',
        '$name: every $type arm result must match ${rule[2]}.$reason',
      );
    }
  }

  check(found.expression);
}
