part of 'proof.dart';

extension on Proof {
  // A clause denotes mathematical integers. A program expression must also
  // stay within the signed native range at *every* arithmetic operation.
  Iterable<_Value> _eval(Expression e, _Path path, Clause? spec) sync* {
    if (--_context.budget < 0) {
      throw const Inconclusive('Too many paths. Split the calculation.');
    }
    final offset = spec?.offset ?? e.offset;
    switch (e) {
      case ParenthesizedExpression(:final expression):
        yield* _eval(expression, path, spec);
        return;
      case BooleanLiteral(:final value):
        yield (path, value);
        return;
      case IntegerLiteral(:final literal):
        final text = literal.lexeme.replaceAll('_', '');
        if (RegExp(r'^[0-9]+$').hasMatch(text)) {
          final n = BigInt.parse(text, radix: 10);
          if (spec != null || n <= _max.constant) {
            yield (path, Integer.number(n));
            return;
          }
        }
      case SimpleIdentifier() || ThisExpression():
        final key = e.toSource();
        if (path.env[key] case final value?) {
          yield (path, value);
          return;
        }
        if (path.env['this'] case final _EnumValue receiver) {
          yield (path, _property(receiver, key, offset));
          return;
        }
        unsupported(offset, '$name: unknown input or local "$key".');
      // List predicates bind one stable, typed projection of an arbitrary row.
      case PrefixedIdentifier() || PropertyAccess()
          when path.env[e.toSource()] is _Instant:
        yield (path, path.env[e.toSource()]!);
        return;
      case PrefixedIdentifier(:final prefix, :final identifier)
          when path.env[prefix.name] is _EnumValue:
        final receiver = path.env[prefix.name] as _EnumValue;
        yield (path, _property(receiver, identifier.name, offset));
        return;
      case PropertyAccess(target: ThisExpression(), :final propertyName)
          when _fields.contains(propertyName.name):
        yield (path, path.env[propertyName.name]!);
        return;
      case PropertyAccess(target: ThisExpression(), :final propertyName)
          when path.env['this'] is _EnumValue:
        yield (
          path,
          _property(path.env['this'] as _EnumValue, propertyName.name, offset),
        );
        return;
      case DotShorthandPropertyAccess() || PrefixedIdentifier():
        yield (path, _enums.constant(e, offset));
        return;
      case SwitchExpression() when spec == null:
        for (final (p, subject) in _eval(e.expression, path, null)) {
          if (subject is! _EnumValue) {
            unsupported(offset, 'Expected a same-file enum in switch.');
          }
          yield* _eval(_enums.arm(e, subject), p, null);
        }
        return;
      case ConditionalExpression():
        for (final (next, value) in _eval(e.condition, path, spec)) {
          yield* _eval(
            _bool(value, offset) ? e.thenExpression : e.elseExpression,
            next,
            spec,
          );
        }
        return;
      case MethodInvocation()
          when e.target != null && _timeMethods.contains(e.methodName.name):
        yield* _timeCall(e, path, spec);
        return;
      case MethodInvocation() when spec == null:
        yield* _call(e, path);
        return;
      case PrefixExpression():
        for (final (next, value) in _eval(e.operand, path, spec)) {
          switch ((e.operator.lexeme, value)) {
            case ('!', bool b):
              yield (next, !b);
            case ('-', Integer n):
              yield (next, _arithmetic(-n, next, e, spec));
            default:
              unsupported(offset, '$name: expected !bool or -int.');
          }
        }
        return;
      case BinaryExpression():
        final op = e.operator.lexeme;
        for (final (next, left) in _eval(e.leftOperand, path, spec)) {
          if (spec == null &&
              ((op == '&&' && left == false) || (op == '||' && left == true))) {
            yield (next, left);
            continue;
          }
          for (final (last, right) in _eval(e.rightOperand, next, spec)) {
            if (left is Integer && right is Integer) {
              final difference = left - right;
              switch (op) {
                case '+':
                  yield (last, _arithmetic(left + right, last, e, spec));
                case '-':
                  yield (last, _arithmetic(difference, last, e, spec));
                case '*':
                  if (!left.isConstant &&
                      !right.isConstant &&
                      _context.decisions is BuiltinDecisions) {
                    unsupported(
                      offset,
                      '$name: multiplying two variable quantities requires --solver=z3 or --solver=cvc5.',
                    );
                  }
                  yield (last, _arithmetic(left * right, last, e, spec));
                default:
                  yield* _compare(last, difference, op, offset);
              }
            } else if (left is _Instant && right is _Instant) {
              if (spec == null ||
                  !const {'<', '<=', '>', '>='}.contains(op) ||
                  left.type != right.type) {
                unsupported(
                  offset,
                  '$name: use chronological comparisons on matching time types.',
                );
              }
              yield* _compare(last, left.ticks - right.ticks, op, offset);
            } else if (left is _Ordering &&
                right is Integer &&
                right.isConstant &&
                right.constant == BigInt.zero) {
              yield* _compare(last, left.delta, op, offset);
            } else if (left is bool &&
                right is bool &&
                (op == '&&' || op == '||')) {
              yield (last, op == '&&' ? left && right : left || right);
            } else if ((op == '==' || op == '!=') &&
                (left is bool && right is bool ||
                    left is _EnumValue && right is _EnumValue)) {
              yield (last, (left == right) == (op == '=='));
            } else {
              unsupported(offset, '$name: invalid operands for "$op".');
            }
          }
        }
        return;
    }
    unsupported(
      offset,
      '$name: cannot verify "${e.toSource()}". Extract a pure int/bool rule.',
    );
  }

  Iterable<(_Path, bool)> _compare(
    _Path path,
    Integer difference,
    String op,
    int offset,
  ) sync* {
    switch (op) {
      case '<=':
        yield* _split(path, difference);
      case '>=':
        yield* _split(path, -difference);
      case '<':
        yield* _split(path, difference + Integer.one);
      case '>':
        yield* _split(path, -difference + Integer.one);
      case '==' || '!=':
        for (final (p, le) in _split(path, difference)) {
          if (!le) {
            yield (p, op == '!=');
          } else {
            for (final (q, ge) in _split(p, -difference)) {
              yield (q, ge == (op == '=='));
            }
          }
        }
      default:
        unsupported(offset, '$name: expected a comparison.');
    }
  }

  Iterable<(_Path, bool)> _split(_Path path, Integer leZero) sync* {
    if (path.assuming(leZero) case final yes?) yield (yes, true);
    if (path.assuming(Integer.one - leZero) case final no?) yield (no, false);
  }

  Integer _arithmetic(Integer value, _Path path, Expression e, Clause? spec) {
    if (spec == null) {
      final bad =
          path.assuming(value - _min + Integer.one) ??
          path.assuming(_max - value + Integer.one);
      if (bad != null) {
        throw Problem(
          e.offset,
          'possible_overflow',
          '$name: ${e.toSource()} exceeds signed 64-bit range for ${bad.describe(_inputs)}. Guard the operation or bound the inputs.',
        );
      }
    }
    return value;
  }
}
