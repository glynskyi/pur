part of 'sort.dart';

// We can distinguish *occurrences* even when they refer to the same object.
// Signs are symbolic ordering classes. Arithmetic on a comparator result
// would observe its magnitude (and could overflow), so it is never modeled.
enum _Item { left, right }

final class const _Pair(final _Item item);
final class _Key(final _Item item);
final class _Position(final _Item item);
final class const _Sign(final int value);

final class _Order(
  final _Sort spec,
  final int relation,
  final int position,
  final Map<String, Object> env, {
  final _Item Function(IndexExpression)? read,
}) {
  int _between(_Item a, _Item b, int order) => a == b
      ? 0
      : a == _Item.left
      ? order
      : -order;

  bool test(Expression e) {
    final value = eval(e);
    if (value is bool) return value;
    spec.reject(e, 'Expected a comparison of the two items.');
  }

  Object eval(Expression expr) {
    final e = _unwrap(expr);
    switch (e) {
      case SimpleIdentifier() when env.containsKey(e.name):
        return env[e.name]!;
      case IndexExpression() when read != null:
        return read!(e);
      case PrefixedIdentifier():
        final pair = env[e.prefix.name];
        if (pair is _Item && e.identifier.name == spec.field) return _Key(pair);
        if (pair is _Pair) {
          if (e.identifier.name == r'$1') return _Position(pair.item);
          if (e.identifier.name == r'$2') return pair.item;
        }
      case PropertyAccess(
            target: final target?,
            isNullAware: false,
            isCascaded: false,
          )
          when e.propertyName.name == spec.field:
        final item = eval(target);
        if (item is _Item) return _Key(item);
      case BooleanLiteral():
        return e.value;
      case IntegerLiteral(value: 0):
        return const _Sign(0);
      case PrefixExpression() when e.operator.lexeme == '!':
        return !test(e.operand);
      case ConditionalExpression():
        return eval(test(e.condition) ? e.thenExpression : e.elseExpression);
      case MethodInvocation()
          when !e.isNullAware &&
              !e.isCascaded &&
              e.typeArguments == null &&
              !e.argumentList.arguments.any((a) => a is NamedArgument):
        final method = e.methodName.name;
        final args = e.argumentList.arguments;
        if (e.target == null && method == spec.compare && args.length == 2) {
          final a = eval(args.first.argumentExpression);
          final b = eval(args.last.argumentExpression);
          if (a is _Item && b is _Item) return _Sign(_between(a, b, relation));
        }
        if (e.target == null && method == spec.key && args.length == 1) {
          final a = eval(args.single.argumentExpression);
          if (a is _Item) return _Key(a);
        }
        if (e.target != null && method == 'compareTo' && args.length == 1) {
          return _Sign(
            _compare(e, eval(e.target!), eval(args.single.argumentExpression)),
          );
        }
      case BinaryExpression():
        final op = e.operator.lexeme;
        if (op == '&&') return test(e.leftOperand) && test(e.rightOperand);
        if (op == '||') return test(e.leftOperand) || test(e.rightOperand);
        final l = eval(e.leftOperand), r = eval(e.rightOperand);
        final sign = _compare(e, l, r);
        return switch (op) {
          '<' => sign < 0,
          '>' => sign > 0,
          '<=' => sign <= 0,
          '>=' => sign >= 0,
          '==' => sign == 0,
          '!=' => sign != 0,
          _ => spec.reject(
            e,
            'Compare keys directly. Subtraction can overflow.',
          ),
        };
    }
    spec.reject(
      e,
      'Use items, keys or the declared comparator, testing only its sign.',
    );
  }

  int _compare(Expression e, Object l, Object r) => switch ((l, r)) {
    (_Item a, _Item b)
        when spec.key == null && spec.field == null && spec.compare == null =>
      _between(a, b, relation),
    (_Key a, _Key b) => _between(a.item, b.item, relation),
    (_Position a, _Position b) => _between(a.item, b.item, position),
    (_Sign a, _Sign b) when a.value == 0 || b.value == 0 => a.value.compareTo(
      b.value,
    ),
    _ => spec.reject(e, 'Compare two keys or the comparator result with zero.'),
  };

  void bind(VariableDeclaration local) {
    final name = local.name.lexeme;
    spec.fresh(local, name, env.keys);
    env[name] = eval(local.initializer!);
  }
}
