part of 'collections.dart';

typedef _Sum = ({String list, List<String> fields});

_Sum _parseSum(Expression e, int offset) {
  if (e is MethodInvocation &&
      e.target is SimpleIdentifier &&
      e.methodName.name == 'sum' &&
      !e.isNullAware &&
      e.typeArguments == null &&
      e.argumentList.arguments.length == 1) {
    final path = e.argumentList.arguments.single.argumentExpression.toSource();
    if (RegExp('^$callPath\$').hasMatch(path) &&
        e.argumentList.arguments.single is! NamedArgument) {
      return (list: e.target!.toSource(), fields: path.split('.'));
    }
  }
  throw Problem(
    offset,
    'invalid_contract',
    'Use result.sum(total) == rows.sum(amount).',
  );
}

MethodInvocation? _call(Expression? e, String name) =>
    e is MethodInvocation &&
        !e.isNullAware &&
        !e.isCascaded &&
        e.methodName.name == name
    ? e
    : null;

FunctionExpression _callback(MethodInvocation call, int arity) {
  final args = call.argumentList.arguments;
  final value = args.lastOrNull?.argumentExpression;
  if (args.length != (call.methodName.name == 'fold' ? 2 : 1) ||
      value is! FunctionExpression ||
      value.body.isAsynchronous ||
      value.body.isGenerator ||
      value.parameters?.parameters.length != arity ||
      value.parameters!.parameters.any(
        (p) => p.name == null || !p.isRequiredPositional,
      )) {
    unsupported(
      call.offset,
      'Use an inline callback with $arity positional parameters.',
    );
  }
  return value;
}

String _parameter(FunctionExpression callback, int position) =>
    callback.parameters!.parameters[position].name!.lexeme;

Expression _returned(FunctionExpression callback) =>
    _directResult(callback.body) ??
    unsupported(
      callback.offset,
      'Return a single expression from the callback.',
    );

bool _reads(Expression? expression, String variable, String field) =>
    expression is PrefixedIdentifier &&
    expression.prefix.name == variable &&
    expression.identifier.name == field;

bool _project(FunctionExpression callback, String field) =>
    _reads(_returned(callback), _parameter(callback, 0), field);

/// Recognize a sum by the contribution made by each input. A zero seed and
/// a single addition preserve multiplicities, even for an empty group.
bool _sums(Expression e, String group, String field) {
  final fold = _call(e, 'fold');
  if (fold != null && _named(fold.target, group)) {
    final cb = _callback(fold, 2);
    final add = _returned(cb);
    if (_literal(fold.argumentList.arguments.first.argumentExpression) != 0 ||
        add is! BinaryExpression ||
        add.operator.lexeme != '+') {
      return false;
    }
    bool pair(Expression a, Expression b) =>
        _named(a, _parameter(cb, 0)) && _reads(b, _parameter(cb, 1), field);
    return pair(add.leftOperand, add.rightOperand) ||
        pair(add.rightOperand, add.leftOperand);
  }
  final direct = _call(e, 'sumBy') ?? _call(e, 'sumOf');
  if (direct != null && _named(direct.target, group)) {
    return _project(_callback(direct, 1), field);
  }
  return false;
}

extension on ListProof {
  Never _wrong(AstNode at, String reason) =>
      throw Problem(at.offset, 'ensures_failed', '$name: $reason');

  void _checkSum(Clause clause, Expression left, Expression right) {
    final out = _parseSum(left, clause.offset);
    final input = _parseSum(right, clause.offset);
    if (out.list != 'result' ||
        input.list == 'result' ||
        input.fields.length != 1) {
      throw Problem(
        clause.offset,
        'invalid_contract',
        'Compare a result total with an input field total.',
      );
    }
    final inputType = _inputType(input.list, clause.offset);
    _models.requireInt(inputType, input.fields.single);
    final result = _directResult(body);
    if (result == null) {
      _buckets(input, out.fields);
      return;
    }
    if (out.fields.length != 1) {
      unsupported(clause.offset, 'Only counted loops support a nested total.');
    }
    _flat(result, input, out.fields.single);
  }

  String _inputType(String input, int offset) {
    for (final p in parameters?.parameters ?? <FormalParameter>[]) {
      final type = _elementType(p.type);
      if (p.name?.lexeme == input && type != null) {
        return type;
      }
    }
    unsupported(
      offset,
      '$name: declare a List parameter named $input with an explicit element type.',
    );
  }

  Expression _amount(Expression made, String field) {
    final value = _models.argument(made, field);
    _models.requireInt(invocationName(made)!, field);
    return value;
  }

  void _flat(Expression result, _Sum input, String field) {
    final materialize = _call(result, 'toList');
    final map = _call(materialize?.target, 'map');
    final grouped = _call(result, 'mapNotNull');
    if (grouped != null || (map != null && !_named(map.target, input.list))) {
      _partition(grouped ?? map!, input, field);
      return;
    }
    if (map != null && _named(map.target, input.list)) {
      result.accept(_OnlyUses({input.list: map.target!}));
      final cb = _callback(map, 1);
      final value = _amount(_returned(cb), field);
      if (!_reads(value, _parameter(cb, 0), input.fields.single)) {
        _wrong(
          value,
          '$field must carry ${input.fields.single} once per item.',
        );
      }
      return;
    }
    final groupMap = _call(result, 'mapToList');
    final grouping = _call(groupMap?.target, 'groupBy');
    if (groupMap != null && grouping != null) {
      final source = grouping.target;
      final sort = _call(source, 'sortedBy');
      if (!_named(sort == null ? source : sort.target, input.list)) {
        unsupported(grouping.offset, 'Group the entire input ${input.list}.');
      }
      final cb = _callback(groupMap, 2);
      final group = _parameter(cb, 1);
      if (group == input.list) {
        unsupported(cb.offset, 'Use distinct names for the input and group.');
      }
      final amount = _amount(_returned(cb), field);
      if (!_sums(amount, group, input.fields.single)) {
        _wrong(
          amount,
          'Expected a sum of ${input.fields.single} over each group.',
        );
      }
      result.accept(
        _OnlyUses({input.list: (sort == null ? source : sort.target)!}),
      );
      cb.body.accept(_OnlyUses({group: (amount as MethodInvocation).target!}));
      return;
    }
    unsupported(
      result.offset,
      '$name: expected a direct map or a groupBy followed by mapToList.',
    );
  }
}
