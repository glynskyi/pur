part of 'collections.dart';

/// Project a single arbitrary input row onto its integer key. The only
/// supported filter is equality with the loop counter. The unit step proves
/// uniqueness. Two arithmetic queries establish coverage for all such keys.
extension on ListProof {
  void _buckets(_Sum input, List<String> fields) {
    final loop = _loop;
    final locals = loop.locals.entries.toList();
    if (fields.length > 2 ||
        locals.length != fields.length ||
        loop.counter == input.list ||
        loop.locals.containsKey(input.list)) {
      unsupported(
        body.offset,
        'Use one filtered group and optionally a single summary helper.',
      );
    }
    final group = locals.first;
    final toList = _call(group.value, 'toList');
    final filter = _call(toList == null ? group.value : toList.target, 'where');
    if (filter == null || !_named(filter.target, input.list)) {
      unsupported(
        group.value.offset,
        'Filter ${input.list} directly once per iteration.',
      );
    }
    final cb = _callback(filter, 1);
    final row = _parameter(cb, 0);
    final test = _returned(cb);
    if (test is! BinaryExpression ||
        test.operator.lexeme != '==' ||
        row == loop.counter ||
        !_named(test.rightOperand, loop.counter)) {
      unsupported(
        test.offset,
        'Compare the key with ${loop.counter} using ==.',
      );
    }
    final selector = test.leftOperand.toSource();
    if (!selector.startsWith('$row.') ||
        !RegExp('^$callPath\$').hasMatch(selector)) {
      unsupported(test.offset, 'Use a direct integer key.');
    }
    final path = selector.substring(row.length + 1);
    _coverage(input.list, path, test.offset);
    final item = loop.item;
    final value = _models.argument(item, fields.first);
    final type = invocationName(item)!;
    final uses = <String, AstNode>{input.list: filter.target!};
    if (fields.length == 1) {
      _models.requireInt(type, fields.first);
      if (!_sums(value, group.key, input.fields.single)) {
        _wrong(
          value,
          'Expected the sum of ${input.fields.single} in ${group.key}.',
        );
      }
      uses[group.key] = (value as MethodInvocation).target!;
    } else {
      final summary = locals.last;
      final call = summary.value;
      final nestedType = _elementType(_models._field(type, fields.first));
      if (nestedType == null ||
          !_named(value, summary.key) ||
          call is! MethodInvocation ||
          call.target != null ||
          call.isCascaded ||
          call.argumentList.arguments.length != 1 ||
          !_named(
            call.argumentList.arguments.single.argumentExpression,
            group.key,
          )) {
        _wrong(
          item,
          'Pass the filtered list to the helper and store its result in ${fields.first}.',
        );
      }
      uses[group.key] = call.argumentList.arguments.single.argumentExpression;
      uses[summary.key] = value;
      _helper(call, input, nestedType, fields.last);
    }
    body.accept(_OnlyUses(uses));
  }

  /// Require the same file to have an independent, unconditional proof of
  /// the helper contract. The file fails if either declaration fails.
  void _helper(
    MethodInvocation call,
    _Sum input,
    String nestedType,
    String output,
  ) {
    final target = call.methodName.name;
    final owner = node.parent;
    final Iterable<AnnotatedNode> candidates = switch (owner) {
      CompilationUnit() =>
        owner.declarations.whereType<FunctionDeclaration>().where(
          (d) => d.name.lexeme == target,
        ),
      ClassBody() => owner.members.whereType<MethodDeclaration>().where(
        (d) => d.name.lexeme == target,
      ),
      _ => const <AnnotatedNode>[],
    };
    if (candidates.length != 1 ||
        candidates.single == node ||
        _loop.locals.containsKey(target) ||
        parameters!.parameters.any((p) => p.name?.lexeme == target)) {
      unsupported(call.offset, 'Use a distinct helper in this file and scope.');
    }
    final helper = candidates.single;
    final (params, result) = switch (helper) {
      FunctionDeclaration() => (
        helper.functionExpression.parameters,
        helper.returnType,
      ),
      MethodDeclaration() => (helper.parameters, helper.returnType),
      _ => (null, null),
    };
    final list = params?.parameters;
    if (list == null ||
        list.length != 1 ||
        !list.single.isRequiredPositional ||
        _elementType(list.single.type) != _inputType(input.list, call.offset) ||
        _elementType(result) != nestedType) {
      unsupported(
        call.offset,
        'Match the input and nested output list types of $target.',
      );
    }
    final arg = list.single.name?.lexeme;
    final expected = 'result.sum($output) == $arg.sum(${input.fields.single})';
    var guaranteed = false;
    final comment = helper.documentationComment;
    if (comment != null) {
      for (final token in comment.tokens) {
        final clause = readClause(token);
        if (clause?.kind == 'requires') {
          unsupported(
            call.offset,
            '$target must accept every group, including an empty one.',
          );
        }
        if (clause?.kind == 'ensures' &&
            parseContractExpression(clause!.text)?.toSource() == expected) {
          guaranteed = true;
        }
      }
    }
    if (!guaranteed) {
      throw Problem(
        call.offset,
        'missing_contract',
        '$name: add /// @ensures $expected to $target.',
      );
    }
  }

  void _coverage(String input, String path, int offset) {
    final pre = _domain;
    final every = pre == null
        ? null
        : _call(parseContractExpression(pre.text), 'every');
    if (pre == null || every == null || !_named(every.target, input)) {
      unsupported(
        offset,
        'State the key range with @requires $input.every((r) => r.$path >= min && r.$path <= max).',
      );
    }
    _usedDomain = true;
    final type = _inputType(input, offset);
    final keyPath = path.split('.');
    final field = _models._field(type, keyPath.first);
    if (keyPath.length == 1) {
      _models.requireInt(type, path);
    } else if (keyPath.length != 2 ||
        field.toSource() != 'DateTime' ||
        !{
          'day',
          'month',
          'weekday',
          'hour',
          'minute',
          'second',
          'year',
        }.contains(keyPath.last)) {
      unsupported(offset, 'Use an int field or an integer DateTime component.');
    }
    final cb = _callback(every, 1);
    final reference = '${_parameter(cb, 0)}.$path';
    final key = Integer.variable('key');
    Integer literal(int n) => Integer.number(BigInt.from(n));
    final facts = [
      Integer.number(-(BigInt.one << 63)) - key,
      key - Integer.number((BigInt.one << 63) - BigInt.one),
    ];
    void constrain(Expression expr) {
      Never invalid() => unsupported(
        pre.offset,
        'Bound $reference with integer comparisons joined by &&.',
      );
      if (expr is! BinaryExpression) invalid();
      final a = expr.leftOperand, b = expr.rightOperand;
      if (expr.operator.lexeme == '&&') {
        constrain(a);
        constrain(b);
        return;
      }
      Integer term(Expression e) {
        if (e.toSource() == reference) return key;
        final n = _literal(e);
        if (n == null) invalid();
        return literal(n);
      }

      if (a.toSource() != reference && b.toSource() != reference) invalid();
      final x = term(a), y = term(b);
      facts.add(switch (expr.operator.lexeme) {
        '<=' => x - y,
        '>=' => y - x,
        '<' => x - y + Integer.one,
        '>' => y - x + Integer.one,
        _ => invalid(),
      });
    }

    constrain(_returned(cb));
    if (decisions.decide(facts) == null) {
      throw Problem(
        pre.offset,
        'empty_domain',
        '$name: no row satisfies the key bounds.',
      );
    }
    final first = literal(_loop.first), after = first + literal(_loop.length);
    for (final outside in [key - first + Integer.one, after - key]) {
      final witness = decisions.decide([...facts, outside]);
      if (witness != null) {
        throw Problem(
          offset,
          'ensures_failed',
          '$name: an item with $path=${witness["key"]} is never counted.',
        );
      }
    }
  }

  void _checkIndex(PropertyAccess left, Expression right, int offset) {
    final access = left.target! as IndexExpression;
    final field = left.propertyName.name;
    if (!_named(access.target, 'result') ||
        !_named(access.index, 'i') ||
        access.isNullAware ||
        left.isNullAware) {
      unsupported(
        offset,
        'Use result[i].field == i or result[i].field == i + start.',
      );
    }
    final start = _named(right, 'i')
        ? 0
        : right is BinaryExpression &&
              right.operator.lexeme == '+' &&
              _named(right.leftOperand, 'i')
        ? _literal(right.rightOperand)
        : null;
    if (start == null) {
      unsupported(offset, 'Use i or i + a nonnegative literal.');
    }
    final item = _loop.item;
    final value = _amount(item, field);
    if (!_named(value, _loop.counter) ||
        start != _loop.first ||
        _loop.length == 0) {
      _wrong(
        value,
        'Expected $field to equal the loop counter starting at $start for every item.',
      );
    }
  }
}

/// Reject extra reads as well as writes. Passing a list to an unmodelled
/// call can mutate it. A null value means no reference is permitted.
final class _OnlyUses(
  final Map<String, AstNode?> allowed, [
  final Set<AstNode> additional = const {},
]) extends RecursiveAstVisitor<void> {
  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (allowed.containsKey(node.name) &&
        allowed[node.name] != node &&
        !additional.contains(node) &&
        !node.inDeclarationContext() &&
        !node.isQualified) {
      unsupported(
        node.offset,
        'Unexpected extra use of ${node.name} in a list transformation.',
      );
    }
  }
}
