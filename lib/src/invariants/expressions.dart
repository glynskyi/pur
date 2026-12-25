part of 'verifier.dart';

extension _Expressions on _Verifier {
  Linear checked(Linear x, _State s, int at, [Clause? spec]) {
    // Specifications use mathematical integers. Every intermediate machine
    // operation must be exact for that interpretation to apply to Dart code.
    if (spec == null) {
      prove(
        s,
        nativeRange(x),
        at,
        'possible_overflow',
        'The operation may overflow a signed 64-bit int.',
      );
    }
    return x;
  }

  Object eval(Expression e, _State s, [Clause? spec]) {
    tick();
    final at = spec?.offset ?? e.offset;
    Never error(String message) => fail(at, 'unsupported', message);
    Object read(Expression x) => eval(x, s, spec);
    Linear number(IntegerLiteral literal) {
      final text = literal.literal.lexeme.replaceAll('_', '');
      if (!RegExp(r'^[0-9]+$').hasMatch(text)) error('Use decimal integers.');
      return Linear.number(BigInt.parse(text));
    }

    switch (e) {
      case SimpleIdentifier(:final name):
        return s.env[name] ?? error('Unknown name `$name` in loop proof.');
      case IndexExpression(
        target: final target?,
        isNullAware: false,
        :final index,
      ):
        final list = read(target), ix = integer(read(index), at);
        if (list is! _ListInput ||
            ix.terms.keys.any(memory.cells.containsKey)) {
          error('Use a scalar index on a list parameter.');
        }
        prove(
          s,
          le(zero, ix).and(lt(ix, list.length)),
          at,
          'index_out_of_bounds',
          'Cannot establish 0 <= ${index.toSource()} < ${list.id}.length.',
        );
        if (const {'int', 'bool', 'String'}.contains(list.element)) {
          return memory.value(list.id, list.element, ix);
        }
        return _Item(list, ix);
      case PrefixedIdentifier(:final prefix, :final identifier):
        return select(read(prefix), identifier.name, at);
      case PropertyAccess(
        target: final target?,
        isNullAware: false,
        :final propertyName,
      ):
        return select(read(target), propertyName.name, at);
      case MethodInvocation(target: null, typeArguments: null)
          when spec != null && e.methodName.name == 'forall' && !e.isCascaded:
        return all(e, s, spec);
      case ParenthesizedExpression(:final expression):
        return read(expression);
      case BooleanLiteral(:final value):
        return truth(value);
      case IntegerLiteral():
        return checked(number(e), s, at, spec);
      case PrefixExpression(:final operand):
        switch (e.operator.lexeme) {
          case '!':
            return boolean(read(operand), at).not;
          case '-':
            final x = operand is IntegerLiteral
                ? number(operand)
                : integer(read(operand), at);
            return checked(-x, s, at, spec);
          default:
            error('Keep updates in separate statements.');
        }
      case BinaryExpression(:final leftOperand, :final rightOperand):
        final a = read(leftOperand), op = e.operator.lexeme;
        if (op == '&&' || op == '||') {
          final first = boolean(a, at);
          final next = s.assume(op == '&&' ? first : first.not);
          final second = boolean(eval(rightOperand, next, spec), at);
          return op == '&&' ? first.and(second) : first.or(second);
        }
        final b = read(rightOperand);
        if (op == '==' || op == '!=') {
          final same = switch ((a, b)) {
            (Linear x, Linear y) => equal(x, y),
            (Fact x, Fact y) => x.iff(y),
            (_Label x, _Label y) when x.type == y.type => equal(
              x.token,
              y.token,
            ),
            _ => error('Compare two values of the same supported type.'),
          };
          return op == '==' ? same : same.not;
        }
        final x = integer(a, at), y = integer(b, at);
        switch (op) {
          case '<':
            return lt(x, y);
          case '>':
            return lt(y, x);
          case '<=':
            return le(x, y);
          case '>=':
            return le(y, x);
          case '+':
            return checked(x + y, s, at, spec);
          case '-':
            return checked(x - y, s, at, spec);
          case '*':
            if (x.terms.isEmpty) {
              return checked(y.scaled(x.constant), s, at, spec);
            }
            if (y.terms.isEmpty) {
              return checked(x.scaled(y.constant), s, at, spec);
            }
            error('Multiplication needs one constant operand.');
          default:
            error('Unsupported operator `$op` in a loop proof.');
        }
      default:
        error('Expected a side-effect-free expression in a loop proof.');
    }
  }
}
