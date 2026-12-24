part of 'sort.dart';

final _n = Integer.variable('length');
final _pass = Integer.variable('pass');
final _step = Integer.variable('step');
final _one = Integer.one;
final _max = Integer.number((BigInt.one << 63) - BigInt.one);

bool _same(Integer a, Integer b) {
  final difference = a - b;
  return difference.isConstant && difference.constant == BigInt.zero;
}

List<Statement> _statements(Statement s) =>
    s is Block ? s.statements.toList() : [s];

// Every expression in an index is affine. Keep the facts for one arbitrary
// pass/step. Check every intermediate Dart result *before* simplification
// by its enclosing expression (e.g. length + 1 - 1).
final class _Indices(
  final _Sort spec,
  final String list,
  final Map<String, Integer> bindings,
  final List<Integer> facts,
) {
  bool atMost(Integer x, Integer y) {
    final violation = y - x + _one;
    if (violation.isConstant) return violation.constant > BigInt.zero;
    return spec.decisions.decide([...facts, violation]) == null;
  }

  Integer native(AstNode at, Integer value) {
    if (!atMost(value, _max) || !atMost(-_max - _one, value)) {
      spec.fail(
        at,
        'possible_overflow',
        'The index calculation may overflow a signed 64-bit integer.',
      );
    }
    return value;
  }

  Integer value(Expression expr) {
    final e = _unwrap(expr);
    if (e is SimpleIdentifier && bindings.containsKey(e.name)) {
      return bindings[e.name]!;
    }
    if (_field(e, list, 'length') || _field(e, spec.input, 'length')) return _n;
    if (e is IntegerLiteral &&
        e.value != null &&
        RegExp(r'^\d[\d_]*$').hasMatch(e.literal.lexeme)) {
      return native(
        e,
        Integer.number(BigInt.parse(e.literal.lexeme.replaceAll('_', ''))),
      );
    }
    if (e is BinaryExpression && const {'+', '-'}.contains(e.operator.lexeme)) {
      final left = value(e.leftOperand), right = value(e.rightOperand);
      return native(e, e.operator.lexeme == '+' ? left + right : left - right);
    }
    spec.reject(
      e,
      'Use a loop index, length, integer, addition or subtraction.',
    );
  }

  void bind(VariableDeclaration v) {
    final name = v.name.lexeme;
    spec.fresh(v, name, [list, ...bindings.keys]);
    bindings[name] = value(v.initializer!);
  }

  _Indices during(
    String counter,
    Integer current,
    Integer tick,
    Integer count,
  ) => _Indices(
    spec,
    list,
    {...bindings, counter: current},
    [...facts, -tick, tick - count + _one],
  );

  IndexExpression slot(Expression e) {
    final at = _unwrap(e);
    if (at is! IndexExpression ||
        at.isNullAware ||
        at.isCascaded ||
        !_id(at.target, list)) {
      spec.reject(e, 'Use a direct indexed access to $list.');
    }
    return at;
  }
}

// Normalize both for and while to cursor = start + direction * tick,
// 0 <= tick < count. A non-positive count means no iteration. The update
// must execute exactly once on every continuing path.
final class _Sweep(
  final _Indices scope,
  final Integer count,
  final Expression? guard,
  final List<Statement> body,
  final Statement site,
  final String counter,
  final Integer start,
  final bool forward,
) {
  static _Sweep take(
    _Indices before,
    List<Statement> code,
    Integer tick,
    AstNode site,
  ) {
    final spec = before.spec;
    late final VariableDeclaration init;
    late final Expression test, update;
    late final List<Statement> body;
    late final Statement loop;
    if (code.firstOrNull case ForStatement s) {
      final parts = s.forLoopParts;
      if (s.awaitKeyword != null ||
          parts is! ForPartsWithDeclarations ||
          parts.variables.variables.length != 1 ||
          parts.variables.isLate ||
          parts.variables.isFinal ||
          parts.variables.isConst ||
          parts.condition == null ||
          parts.updaters.length != 1) {
        spec.reject(
          s,
          'Use a counted for loop with one counter and one update.',
        );
      }
      loop = code.removeAt(0);
      init = parts.variables.variables.single;
      test = parts.condition!;
      update = parts.updaters.single;
      body = _statements(s.body);
    } else if (code.length >= 2 &&
        code[1] is WhileStatement &&
        _local(code.first, mutable: true) != null) {
      init = _local(code.removeAt(0), mutable: true)!;
      final s = code.removeAt(0) as WhileStatement;
      loop = s;
      test = s.condition;
      body = _statements(s.body);
      if (body.lastOrNull is! ExpressionStatement) {
        spec.fail(
          s,
          'sort_progress',
          'End the while body with one counter update.',
        );
      }
      update = (body.removeLast() as ExpressionStatement).expression;
    } else {
      spec.reject(
        code.firstOrNull ?? site,
        'Expected a counted for loop or a local counter followed by while.',
      );
    }
    final id = init.name.lexeme;
    spec.fresh(init, id, [before.list, ...before.bindings.keys]);
    if (init.initializer == null) spec.reject(init, 'Initialize the counter.');
    final first = before.value(init.initializer!);
    var bound = _unwrap(test);
    Expression? guard;
    if (bound is BinaryExpression && bound.operator.lexeme == '&&') {
      guard = bound.rightOperand;
      bound = _unwrap(bound.leftOperand);
    }
    if (bound is! BinaryExpression ||
        !const {'<', '<=', '>', '>='}.contains(bound.operator.lexeme) ||
        !_id(_unwrap(bound.leftOperand), id) &&
            !_id(_unwrap(bound.rightOperand), id)) {
      spec.reject(
        bound,
        'Test the counter bound first, before any list access.',
      );
    }
    final onLeft = _id(_unwrap(bound.leftOperand), id);
    final limit = before.value(onLeft ? bound.rightOperand : bound.leftOperand);
    final op = bound.operator.lexeme;
    final forward = (op[0] == '<') == onLeft;
    var count = forward ? limit - first : first - limit;
    if (op.endsWith('=')) count = count + _one;
    final here = before.during(
      id,
      forward ? first + tick : first - tick,
      tick,
      count,
    );
    final cursor = here.bindings[id]!;
    final next = forward ? cursor + _one : cursor - _one;
    bool valid() {
      if (update
          case PrefixExpression(:final operand, :final operator) ||
              PostfixExpression(:final operand, :final operator)) {
        return _id(operand, id) && operator.lexeme == (forward ? '++' : '--');
      }
      if (update is AssignmentExpression && _id(update.leftHandSide, id)) {
        final rhs = here.value(update.rightHandSide);
        return switch (update.operator.lexeme) {
          '=' => _same(rhs, next),
          '+=' => _same(cursor + rhs, next),
          '-=' => _same(cursor - rhs, next),
          _ => false,
        };
      }
      return false;
    }

    if (!valid()) {
      spec.fail(
        update,
        'sort_progress',
        '$id must advance by one toward its bound.',
      );
    }
    here.native(update, next);
    return _Sweep(here, count, guard, body, loop, id, first, forward);
  }
}
