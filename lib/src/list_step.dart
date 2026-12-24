part of 'proof.dart';

/// Both outputs start empty. If a single iteration makes the same decision
/// and emits the same value for *every* item and position, induction gives
/// equal prefixes and hence equality at the end of any finite input.
extension ListStepProof on Proof {
  void checkListStep(
    FormalParameterList signature,
    CollectionEquation actual,
    CollectionEquation expected,
    Clause clause,
  ) {
    String input(CollectionEquation eq) {
      if (eq.destination != null || eq.key != null || eq.spread) {
        unsupported(
          clause.offset,
          '$name: return a fresh list with at most one value per item.',
        );
      }
      return eq.source.split('.indexed').first;
    }

    final source = input(actual);
    if (source != input(expected)) {
      unsupported(
        clause.offset,
        '$name: iterate over the list in the contract.',
      );
    }
    final indexed = [
      actual,
      expected,
    ].any((e) => e.source.endsWith('.indexed'));
    final env = <String, Object>{};
    final facts = <Integer>[];
    void integer(String key, {bool position = false}) {
      final n = Integer.variable(key);
      env[key] = n;
      facts.addAll(
        position ? [-n, n - _max + Integer.one] : [_min - n, n - _max],
      );
    }

    integer('element');
    if (indexed) integer('index', position: true);
    final choices = <String>[];
    var hasSource = false;
    for (final (i, p) in signature.parameters.indexed) {
      final symbol = 'p$i';
      final type = p.type?.toSource();
      if (p.functionTypedSuffix == null && p.name?.lexeme != 'result') {
        if (symbol == source && type == 'List<int>') {
          hasSource = true;
          continue;
        }
        if (type == 'int') {
          integer(symbol);
          continue;
        }
        if (type == 'bool') {
          choices.add(symbol);
          continue;
        }
      }
      unsupported(
        p.offset,
        '$name: use a List<int> input and int or bool parameters.',
      );
    }
    if (!hasSource) {
      unsupported(clause.offset, '$name: expected a List<int> parameter.');
    }
    if (choices.length > 10 || signature.parameters.length > 32) {
      throw const Inconclusive('Too many list inputs.');
    }
    _inputs.addAll([...env.keys, ...choices]);
    var paths = [_Path(env, facts, _context.decisions)];
    for (final key in choices) {
      paths = [
        for (final p in paths) ...[p.bind(key, false), p.bind(key, true)],
      ];
    }
    // Only the translator's closed scalar language can enter _eval. In
    // particular an encoded record must never become a call to a user helper.
    Expression scalar(String term) {
      final e = parseContractExpression(term);
      bool valid(Expression node) => switch (node) {
        SimpleIdentifier() =>
          env.containsKey(node.name) || choices.contains(node.name),
        IntegerLiteral() || BooleanLiteral() => true,
        ParenthesizedExpression() => valid(node.expression),
        PrefixExpression() => valid(node.operand),
        BinaryExpression() =>
          valid(node.leftOperand) && valid(node.rightOperand),
        ConditionalExpression() =>
          valid(node.condition) &&
              valid(node.thenExpression) &&
              valid(node.elseExpression),
        _ => false,
      };
      if (e == null || !valid(e)) {
        unsupported(
          clause.offset,
          '$name: expected an integer or boolean expression.',
        );
      }
      return e;
    }

    final guard = scalar(actual.guard), keep = scalar(expected.guard);
    final value = scalar(actual.value), item = scalar(expected.value);
    final eager = actual.evaluations.map(scalar).toList();
    Never fail(_Path p, String reason) {
      final witness = p
          .describe(_inputs)
          .replaceAllMapped(
            RegExp(r'\bp(\d+)='),
            (m) => '${signature.parameters[int.parse(m[1]!)].name!.lexeme}=',
          );
      throw Problem(
        clause.offset,
        'ensures_failed',
        '$name: $reason for $witness.',
      );
    }

    for (final path in paths) {
      // Eager locals can overflow even on paths that append nothing.
      // Subsequent uses are already substituted in the terms.
      for (final init in eager) {
        for (final _ in _eval(init, path, null)) {}
      }
      for (final (branch, take) in _eval(guard, path, null)) {
        for (final (next, wanted) in _eval(keep, branch, clause)) {
          if (_bool(take, clause.offset) != _bool(wanted, clause.offset)) {
            fail(next, take == true ? 'unexpected item' : 'missing item');
          }
          if (take != true) continue;
          for (final (p, x) in _eval(value, next, null)) {
            for (final (q, y) in _eval(item, p, clause)) {
              if (x is! Integer || y is! Integer) {
                unsupported(clause.offset, '$name: emit integer values.');
              }
              final diff = x - y;
              final bad =
                  q.assuming(diff + Integer.one) ??
                  q.assuming(Integer.one - diff);
              if (bad != null) {
                final model = _context.decisions.decide(bad.facts)!;
                fail(
                  bad,
                  'expected ${y.evaluate(model)}, emitted ${x.evaluate(model)}',
                );
              }
            }
          }
        }
      }
    }
  }
}
