part of 'proof.dart';

extension on Proof {
  // A clause denotes mathematical integers. A program expression must also
  // stay within the signed native range at *every* arithmetic operation.
  Iterable<_Value> _eval(Expression e, _Path path, Clause? spec) sync* {
    if (--_budget < 0) {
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
            yield (path, Linear.number(n));
            return;
          }
        }
      case SimpleIdentifier() || ThisExpression():
        final key = e.toSource();
        if (path.env[key] case final value?) {
          yield (path, value);
          return;
        }
        unsupported(offset, '$name: unknown input or local "$key".');
      case DotShorthandPropertyAccess() || PrefixedIdentifier():
        final receiver = path.env['this'];
        if (receiver is _EnumValue) {
          final key = e.toSource();
          final member = key.split('.').last;
          if (_members.contains(member) &&
              (key == '.$member' || key == '${receiver.type}.$member')) {
            yield (path, (type: receiver.type, name: member));
            return;
          }
        }
      case SwitchExpression(expression: ThisExpression(), :final cases)
          when path.env['this'] is _EnumValue && spec == null:
        final receiver = path.env['this'] as _EnumValue;
        for (final arm in cases) {
          final key = arm.guardedPattern.toSource();
          if (key == '.${receiver.name}' ||
              key == '${receiver.type}.${receiver.name}' ||
              key == '_') {
            yield* _eval(arm.expression, path, spec);
            return;
          }
          if (!_members.any(
            (m) => key == '.$m' || key == '${receiver.type}.$m',
          )) {
            unsupported(
              arm.offset,
              '$name: use plain enum cases without guards.',
            );
          }
        }
      case ConditionalExpression():
        for (final (next, value) in _eval(e.condition, path, spec)) {
          yield* _eval(
            _bool(value, offset) ? e.thenExpression : e.elseExpression,
            next,
            spec,
          );
        }
        return;
      case PrefixExpression():
        for (final (next, value) in _eval(e.operand, path, spec)) {
          switch ((e.operator.lexeme, value)) {
            case ('!', bool b):
              yield (next, !b);
            case ('-', Linear n):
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
            if (left is Linear && right is Linear) {
              final difference = left - right;
              switch (op) {
                case '+':
                  yield (last, _arithmetic(left + right, last, e, spec));
                case '-':
                  yield (last, _arithmetic(difference, last, e, spec));
                case '*' when left.terms.isEmpty || right.terms.isEmpty:
                  final product = left.terms.isEmpty
                      ? right.scaled(left.constant)
                      : left.scaled(right.constant);
                  yield (last, _arithmetic(product, last, e, spec));
                case '<=':
                  yield* _split(last, difference);
                case '>=':
                  yield* _split(last, -difference);
                case '<':
                  yield* _split(last, difference + Linear.one);
                case '>':
                  yield* _split(last, -difference + Linear.one);
                case '==' || '!=':
                  for (final (p, le) in _split(last, difference)) {
                    if (!le) {
                      yield (p, op == '!=');
                    } else {
                      for (final (q, ge) in _split(p, -difference)) {
                        yield (q, ge == (op == '=='));
                      }
                    }
                  }
                default:
                  unsupported(
                    offset,
                    '$name: use linear integer arithmetic (+, -, multiplication by a constant) and comparisons.',
                  );
              }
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

  Iterable<(_Path, bool)> _split(_Path path, Linear leZero) sync* {
    if (path.assuming(leZero) case final yes?) yield (yes, true);
    if (path.assuming(Linear.one - leZero) case final no?) yield (no, false);
  }

  Linear _arithmetic(Linear value, _Path path, Expression e, Clause? spec) {
    if (spec == null) {
      final bad =
          path.assuming(value - _min + Linear.one) ??
          path.assuming(_max - value + Linear.one);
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
