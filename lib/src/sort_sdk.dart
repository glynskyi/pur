part of 'sort.dart';

extension on _Sort {
  bool indexedCopy(Expression e) {
    if (e is MethodInvocation &&
        _method(e, 'toList') &&
        e.argumentList.arguments.isEmpty &&
        _field(e.target, input, 'indexed')) {
      return true;
    }
    if (e case ListLiteral(
      constKeyword: null,
      elements: [
        ForElement(
          awaitKeyword: null,
          forLoopParts: ForPartsWithDeclarations parts,
          body: RecordLiteral(
            fields: [SimpleIdentifier first, IndexExpression second],
          ),
        ),
      ],
    )) {
      final v = parts.variables.variables.singleOrNull;
      if (v == null ||
          parts.variables.isLate ||
          v.initializer is! IntegerLiteral ||
          (v.initializer as IntegerLiteral).value != 0) {
        return false;
      }
      final i = v.name.lexeme;
      fresh(v, i, const []);
      final step = parts.updaters.singleOrNull;
      final condition = parts.condition;
      return first.name == i &&
          _id(second.target, input) &&
          !second.isNullAware &&
          _id(second.index, i) &&
          condition is BinaryExpression &&
          _id(condition.leftOperand, i) &&
          condition.operator.lexeme == '<' &&
          _field(condition.rightOperand, input, 'length') &&
          (step is PostfixExpression &&
                  step.operator.lexeme == '++' &&
                  _id(step.operand, i) ||
              step is PrefixExpression &&
                  step.operator.lexeme == '++' &&
                  _id(step.operand, i));
    }
    return false;
  }

  void projection(Expression result, String list) {
    if (result case ListLiteral(
      constKeyword: null,
      elements: [
        ForElement(
          awaitKeyword: null,
          forLoopParts: ForEachPartsWithDeclaration loop,
          body: Expression e,
        ),
      ],
    )) {
      final id = loop.loopVariable.name.lexeme;
      if (_id(loop.iterable, list) && _field(e, id, r'$2') && id != '_') return;
    }
    if (result is MethodInvocation &&
        _method(result, 'toList') &&
        result.argumentList.arguments.isEmpty) {
      final map = result.target;
      if (map is MethodInvocation &&
          _method(map, 'map') &&
          _id(map.target, list)) {
        final f = map.argumentList.arguments.singleOrNull;
        if (f is FunctionExpression &&
            !f.body.isAsynchronous &&
            f.typeParameters == null &&
            f.body is ExpressionFunctionBody) {
          final p = f.parameters?.parameters.singleOrNull;
          if (p != null &&
              p.isRequiredPositional &&
              p.name != null &&
              p.name!.lexeme != '_' &&
              _field(
                (f.body as ExpressionFunctionBody).expression,
                p.name!.lexeme,
                r'$2',
              )) {
            return;
          }
        }
      }
    }
    reject(
      result,
      'Return the payload of each sorted pair exactly once in order.',
    );
  }

  String sdk(
    Expression e,
    String list, {
    required bool indexed,
    bool cascade = false,
  }) {
    if (e is! MethodInvocation ||
        e.isCascaded != cascade ||
        e.isNullAware ||
        !cascade && !_id(e.target, list) ||
        e.methodName.name != 'sort' ||
        e.typeArguments != null) {
      reject(e, 'Sort the entire list exactly once.');
    }
    if (stable && !indexed) {
      fail(
        e,
        'stability_unproved',
        'List.sort may reorder equal keys. Pair each item with its original index and break ties by that index.',
      );
    }
    final args = e.argumentList.arguments;
    final f = args.singleOrNull;
    if (!indexed &&
        !descending &&
        (args.isEmpty && compare == null && key == null ||
            f is SimpleIdentifier && f.name == compare)) {
      return 'listSort';
    }
    if (f is! FunctionExpression ||
        f.body.isAsynchronous ||
        f.body.isGenerator ||
        f.typeParameters != null ||
        f.parameters?.parameters.length != 2) {
      reject(e, 'Supply an inline two-argument comparison.');
    }
    final params = <String>[];
    for (final p in f.parameters!.parameters) {
      final id = p.name?.lexeme;
      if (id == null ||
          !p.isRequiredPositional ||
          p.functionTypedSuffix != null) {
        reject(p, 'Use two item parameters.');
      }
      fresh(p, id, [list, ...params]);
      params.add(id);
    }
    // Distinct positions admit every key relation. Comparing an occurrence
    // to itself allows only equality. This exhausts the abstract domain.
    for (final relation in [-1, 0, 1]) {
      for (final pos in indexed ? [-1, if (relation == 0) 0, 1] : [0]) {
        final order = _Order(this, relation, pos, {
          params.first: indexed ? const _Pair(_Item.left) : _Item.left,
          params.last: indexed ? const _Pair(_Item.right) : _Item.right,
        });
        final sign = _result(order, f.body);
        final requested = descending ? -relation : relation;
        final expected = relation == 0 && indexed ? pos : requested;
        if (sign != expected) {
          if (relation == 0 && indexed) {
            fail(
              f.body,
              'stability_unproved',
              'Equal keys with index sign $pos need the original index order, got sign $sign.',
            );
          }
          fail(
            f.body,
            'sort_order',
            'Expected comparison sign $expected, got $sign for key sign $relation.',
          );
        }
      }
    }
    return indexed ? 'indexed' : 'listSort';
  }

  int _result(_Order order, FunctionBody body) {
    Object? result;
    if (body is ExpressionFunctionBody) {
      result = order.eval(body.expression);
    } else if (body is BlockFunctionBody) {
      for (final s in body.block.statements) {
        final local = _local(s);
        if (local != null) {
          order.bind(local);
        } else if (s is ReturnStatement && s.expression != null) {
          result = order.eval(s.expression!);
          break;
        } else if (s is IfStatement &&
            s.caseClause == null &&
            s.elseStatement == null &&
            s.thenStatement is ReturnStatement &&
            (s.thenStatement as ReturnStatement).expression != null) {
          if (order.test(s.expression)) {
            result = order.eval(
              (s.thenStatement as ReturnStatement).expression!,
            );
            break;
          }
        } else {
          reject(s, 'Use final comparisons followed by a return.');
        }
      }
    }
    if (result is _Sign) return result.value;
    reject(body, 'Return a comparison result on every path.');
  }
}
