part of 'proof.dart';

// A specification and a program each supply an initial value and a
// transition. The invariant relates the two states at the *same* prefix.
enum _Bound { count, length, additive, native }

bool _id(Expression? e, String name) => e is SimpleIdentifier && e.name == name;

bool _field(Expression? e, String target, String name) =>
    e is PrefixedIdentifier &&
    e.prefix.name == target &&
    e.identifier.name == name;

bool _method(Expression? e, String target, String name) =>
    e is MethodInvocation &&
    _id(e.target, target) &&
    !e.isNullAware &&
    !e.isCascaded &&
    e.methodName.name == name &&
    (e.typeArguments == null ||
        name == 'fold' && e.typeArguments!.toSource() == '<int>');

BigInt? _number(Expression? e) {
  if (e is PrefixExpression && e.operator.lexeme == '-') {
    final n = _number(e.operand);
    return n == null ? null : -n;
  }
  if (e is! IntegerLiteral ||
      !RegExp(r'^[0-9_]+$').hasMatch(e.literal.lexeme)) {
    return null;
  }
  return BigInt.tryParse(e.literal.lexeme.replaceAll('_', ''), radix: 10);
}

(List<String>, Expression) _lambda(AstNode? f, int n, int offset) {
  if (f is FunctionExpression &&
      f.body is ExpressionFunctionBody &&
      !f.body.isAsynchronous &&
      f.typeParameters == null &&
      f.parameters?.parameters.length == n) {
    final names = <String>[];
    for (final p in f.parameters!.parameters) {
      final name = p.name?.lexeme;
      if (name == null ||
          name == '_' ||
          names.contains(name) ||
          !p.isRequiredPositional ||
          p.functionTypedSuffix != null ||
          (p.type != null && p.type!.toSource() != 'int')) {
        unsupported(offset, 'Expected distinct int callback parameters.');
      }
      names.add(name);
    }
    return (names, (f.body as ExpressionFunctionBody).expression);
  }
  unsupported(offset, 'Use an inline arrow function with $n parameters.');
}

final class _Reduction(
  final _Bound bound, {
  final BigInt? seed,
  final String? accumulator,
  final String? element,
  final Expression? expression,
  final Statement? statement,
  final bool reduce = false,
}) {
  BigInt get initial => seed ?? BigInt.zero;

  static _Reduction read(Expression? e, String list, int offset) {
    if (_field(e, list, 'length')) return _Reduction(.length);
    if (_field(e, list, 'sum')) return _Reduction(.additive);
    if (e is PropertyAccess &&
        !e.isNullAware &&
        !e.isCascaded &&
        e.propertyName.name == 'length' &&
        _method(e.target, list, 'where')) {
      final call = e.target! as MethodInvocation;
      final (params, condition) = _lambda(
        call.argumentList.arguments.singleOrNull,
        1,
        offset,
      );
      return _Reduction(.count, element: params.single, expression: condition);
    }
    final reduce = _method(e, list, 'reduce');
    if (e is MethodInvocation && (reduce || _method(e, list, 'fold'))) {
      final args = e.argumentList.arguments;
      if (args.length == (reduce ? 1 : 2) &&
          args.every((a) => a is Expression)) {
        final seed = reduce ? null : _number(args.first.argumentExpression);
        if (!reduce &&
            (seed == null || seed < _min.constant || seed > _max.constant)) {
          unsupported(offset, 'Use a signed integer literal as the fold seed.');
        }
        final ([a, x], step) = _lambda(args.last, 2, offset);
        final sum =
            !reduce &&
            step is BinaryExpression &&
            step.operator.lexeme == '+' &&
            (_id(step.leftOperand, a) && _id(step.rightOperand, x) ||
                _id(step.leftOperand, x) && _id(step.rightOperand, a));
        bool unitStep(Expression expr) => switch (expr) {
          ConditionalExpression() =>
            unitStep(expr.thenExpression) && unitStep(expr.elseExpression),
          ParenthesizedExpression() => unitStep(expr.expression),
          BinaryExpression() when expr.operator.lexeme == '+' =>
            _id(expr.leftOperand, a) &&
                    _number(expr.rightOperand) == BigInt.one ||
                _id(expr.rightOperand, a) &&
                    _number(expr.leftOperand) == BigInt.one,
          _ => _id(expr, a),
        };
        return _Reduction(
          sum
              ? .additive
              : seed == BigInt.zero && unitStep(step)
              ? .count
              : .native,
          seed: seed,
          reduce: reduce,
          accumulator: a,
          element: x,
          expression: step,
        );
      }
    }
    unsupported(
      offset,
      'Use $list.length, $list.where(...).length, $list.sum, $list.fold or $list.reduce.',
    );
  }

  static _Reduction implementation(
    FunctionBody body,
    String list,
    Set<String> names,
  ) {
    if (body is ExpressionFunctionBody) {
      return read(body.expression, list, body.offset);
    }
    if (body is BlockFunctionBody) {
      final statements = body.block.statements;
      if (statements case [ReturnStatement(:final expression)]) {
        return read(expression, list, body.offset);
      }
      if (statements case [
        VariableDeclarationStatement(:final variables),
        ForStatement(
          awaitKeyword: null,
          forLoopParts: ForEachPartsWithDeclaration(
            :final iterable,
            :final loopVariable,
          ),
          body: final step,
        ),
        ReturnStatement(:final expression),
      ]) {
        final v = variables.variables.singleOrNull;
        final acc = v?.name.lexeme;
        final row = loopVariable.name.lexeme;
        final reduce = _field(v?.initializer, list, 'first');
        final seed = _number(v?.initializer);
        final input = reduce
            ? _method(iterable, list, 'skip') &&
                  iterable is MethodInvocation &&
                  iterable.argumentList.arguments.length == 1 &&
                  iterable.argumentList.arguments.single is Expression &&
                  _number(
                        iterable
                            .argumentList
                            .arguments
                            .single
                            .argumentExpression,
                      ) ==
                      BigInt.one
            : _id(iterable, list);
        if (acc != null &&
            _id(expression, acc) &&
            input &&
            !variables.isLate &&
            !variables.isConst &&
            [null, 'int'].contains(variables.type?.toSource()) &&
            [null, 'int'].contains(loopVariable.type?.toSource()) &&
            !names.contains(acc) &&
            !names.contains(row) &&
            acc != row &&
            acc != '_' &&
            row != '_' &&
            (reduce ||
                seed != null &&
                    seed >= _min.constant &&
                    seed <= _max.constant)) {
          return _Reduction(
            .native,
            seed: seed,
            accumulator: acc,
            element: row,
            statement: step,
            reduce: reduce,
          );
        }
      }
    }
    unsupported(
      body.offset,
      'Initialize one int, update it in a for-in loop and return it.',
    );
  }
}

// A uniform interval for the elements and a bound on the number of steps.
// Never assume bounds that were not supplied by the contract or Dart.
final class _Domain {
  BigInt lo = _min.constant, hi = _max.constant, limit = _max.constant;
  bool nonempty = false;

  void read(Clause c, String list) {
    final e = parseContractExpression(c.text);
    if (_field(e, list, 'isNotEmpty')) {
      nonempty = true;
    } else if (e is BinaryExpression &&
        _field(e.leftOperand, list, 'length') &&
        const {'<=', '<'}.contains(e.operator.lexeme) &&
        _number(e.rightOperand) != null) {
      final n =
          _number(e.rightOperand)! -
          (e.operator.lexeme == '<' ? BigInt.one : BigInt.zero);
      if (n < limit) limit = n;
    } else if (e is MethodInvocation && _method(e, list, 'every')) {
      final (names, predicate) = _lambda(
        e.argumentList.arguments.singleOrNull,
        1,
        c.offset,
      );
      void bound(Expression expr) {
        if (expr is ParenthesizedExpression) return bound(expr.expression);
        if (expr is BinaryExpression) {
          if (expr.operator.lexeme == '&&') {
            bound(expr.leftOperand);
            return bound(expr.rightOperand);
          }
          final left = _id(expr.leftOperand, names.single);
          final n = _number(left ? expr.rightOperand : expr.leftOperand);
          final op = expr.operator.lexeme;
          if (n != null &&
              (left || _id(expr.rightOperand, names.single)) &&
              const {'<', '<=', '>', '>='}.contains(op)) {
            final lower = left == op.startsWith('>');
            final edge = op.length == 2
                ? n
                : (lower ? n + BigInt.one : n - BigInt.one);
            if (lower && edge > lo) lo = edge;
            if (!lower && edge < hi) hi = edge;
            return;
          }
        }
        unsupported(c.offset, 'Use integer bounds on the element in every().');
      }

      bound(predicate);
    } else {
      unsupported(
        c.offset,
        'Expected $list.every(...), $list.length <= N or $list.isNotEmpty.',
      );
    }
  }
}

extension ReductionProof on Proof {
  bool checkReduction(
    FormalParameterList? parameters,
    FunctionBody body,
    List<Clause> clauses,
    String scope,
  ) {
    final lists = parameters?.parameters.where(
      (p) => p.type?.toSource() == 'List<int>',
    );
    final list = lists?.singleOrNull?.name?.lexeme;
    if (list == null ||
        !clauses.any(
          (c) =>
              c.kind == 'ensures' && RegExp(r'^result\s*==').hasMatch(c.text),
        )) {
      return false;
    }
    final type = switch (node) {
      FunctionDeclaration(:final returnType) ||
      MethodDeclaration(:final returnType) => returnType,
      _ => null,
    };
    if (type?.toSource() != 'int') return false;
    if (body.isAsynchronous || body.isGenerator) {
      unsupported(body.offset, 'Expected a synchronous reduction.');
    }
    final domain = _Domain();
    final names = <String>{};
    final inputs = <String, Object>{};
    final flags = <String>[];
    final facts = <Integer>[];
    for (final p in parameters!.parameters) {
      final id = p.name?.lexeme;
      if (id == null ||
          id == '_' ||
          id == 'result' ||
          !names.add(id) ||
          p.functionTypedSuffix != null) {
        unsupported(p.offset, 'Use distinct named inputs.');
      }
      if (id == list) continue;
      if (p.type?.toSource() == 'int') {
        final n = Integer.variable(id);
        inputs[id] = n;
        facts.addAll([_min - n, n - _max]);
      } else if (p.type?.toSource() == 'bool') {
        flags.add(id);
      } else {
        unsupported(p.offset, 'Use one List<int> with int or bool parameters.');
      }
    }
    if (flags.length > 10 || names.length > 32) {
      throw const Inconclusive('Too many reduction inputs.');
    }
    final actual = _Reduction.implementation(body, list, names);
    for (final c in clauses.where((c) => c.kind == 'requires')) {
      domain.read(c, list);
    }
    if (domain.lo > domain.hi && domain.limit > BigInt.zero) {
      domain.limit = BigInt.zero;
    }
    if (domain.limit < BigInt.zero ||
        domain.nonempty && domain.limit == BigInt.zero) {
      throw Problem(
        clauses.first.offset,
        'impossible_requires',
        '$name: no list satisfies the domain.',
      );
    }
    if (domain.nonempty != actual.reduce) {
      unsupported(
        body.offset,
        'Pair a reduction seeded from first with @requires $list.isNotEmpty.',
      );
    }
    _inputs.addAll([...inputs.keys, ...flags]);
    var paths = [_Path(inputs, facts, _context.decisions)];
    for (final flag in flags) {
      paths = [
        for (final p in paths) ...[p.bind(flag, false), p.bind(flag, true)],
      ];
    }
    for (final c in clauses.where((c) => c.kind != 'requires')) {
      final eq = parseContractExpression(c.text);
      if (c.kind != 'ensures' ||
          eq is! BinaryExpression ||
          eq.operator.lexeme != '==' ||
          !_id(eq.leftOperand, 'result')) {
        unsupported(c.offset, 'Expected result == a list reduction.');
      }
      final ref = _Reduction.read(eq.rightOperand, list, c.offset);
      if (actual.reduce != ref.reduce) {
        unsupported(c.offset, 'Both reductions must agree on empty input.');
      }
      final loop = _Induction(
        this,
        list,
        domain,
        actual,
        ref,
        c,
        '$scope$name',
      );
      for (final path in paths) {
        loop.prove(path);
      }
    }
    return true;
  }
}

final class _Induction(
  final Proof proof,
  final String list,
  final _Domain domain,
  final _Reduction program,
  final _Reduction spec,
  final Clause contract,
  final String name,
) {
  final _x = Integer.variable('#element');
  final _prior = Integer.variable('#prior');
  final _size = Integer.variable('#prefix');

  void prove(_Path p) {
    final zero = Integer.number(BigInt.zero);
    final lo = Integer.number(domain.lo), hi = Integer.number(domain.hi);
    final prior = Integer.number(spec.initial);
    if (!spec.reduce && program.initial != spec.initial) {
      _fail(p, [], prior, Integer.number(program.initial));
    }
    final start = spec.reduce ? BigInt.one : BigInt.zero;
    if (domain.limit <= start) return;
    final step = _Path(p.env, [...p.facts, lo - _x, _x - hi], p.decisions);
    // Keep the first transition concrete so that a failure can be replayed.
    final initial = spec.reduce ? _prior : prior;
    final first = spec.reduce
        ? _Path(step.env, [
            ...step.facts,
            lo - _prior,
            _prior - hi,
          ], p.decisions)
        : step;
    _checkStep(first, initial, [if (spec.reduce) _prior, _x]);
    if (domain.limit <= start + BigInt.one) return;
    final count = Integer.number(domain.limit);
    final rows = [
      ...step.facts,
      Integer.one - _size,
      _size - count + Integer.one,
      _min - _prior,
      _prior - _max,
    ];
    // These are prefix bounds for the reference recurrence. They follow
    // from the seed and either a 0/1 increment or the per-item interval.
    // Equality of the two prior values is the induction hypothesis.
    switch (spec.bound) {
      case _Bound.length:
        rows.addAll([_size - _prior, _prior - _size]);
      case _Bound.count:
        rows.addAll([zero - _prior, _prior - _size]);
      case _Bound.additive:
        rows.addAll([prior + lo * _size - _prior, _prior - prior - hi * _size]);
      case _Bound.native:
        if (spec.reduce) rows.add(Integer.number(BigInt.two) - _size);
    }
    if (p.decisions.decide(rows) == null) {
      throw const Inconclusive('No feasible induction step.');
    }
    _checkStep(_Path(p.env, rows, p.decisions), _prior, null);
  }

  void _checkStep(_Path path, Integer prior, List<Integer>? prefix) {
    for (final (p, x) in _transition(program, path, prior, null)) {
      // Do not leak implementation locals into the specification.
      for (final (q, y) in _transition(
        spec,
        _Path(path.env, p.facts, p.decisions),
        prior,
        contract,
      )) {
        final diff = x - y;
        final bad =
            q.assuming(diff + Integer.one) ?? q.assuming(Integer.one - diff);
        if (bad != null) {
          if (prefix == null) {
            final model = q.decisions.decide(bad.facts)!;
            throw Problem(
              contract.offset,
              'unproved_step',
              '$name: induction failed at prior=${prior.evaluate(model)}, element=${_x.evaluate(model)}. This prefix may be unreachable.',
            );
          }
          _fail(_Path(path.env, bad.facts, bad.decisions), prefix, y, x);
        }
      }
    }
  }

  Never _fail(_Path p, List<Integer> items, Integer ref, Integer actual) {
    final model = p.decisions.decide(p.facts)!;
    final expected = ref.evaluate(model);
    final got = actual.evaluate(model);
    final values = items.map((n) => n.evaluate(model).toInt()).toList();
    final args = <String, Object>{
      list: List<int>.unmodifiable(values),
      for (final k in proof._inputs)
        k: switch (p.env[k]!) {
          Integer n => n.evaluate(model).toInt(),
          final v => v,
        },
    };
    throw Problem(
      contract.offset,
      'ensures_failed',
      '$name: expected $expected, got $got for $args.',
      expected.isValidInt && got.isValidInt
          ? Counterexample(
              declaration: name,
              inputs: args,
              expected: expected.toInt(),
              actual: got.toInt(),
            )
          : null,
    );
  }

  Iterable<_Value> _eval(Expression e, _Path path, Clause? clause) {
    bool scalar(Expression x) => switch (x) {
      IntegerLiteral() || BooleanLiteral() => true,
      SimpleIdentifier() => path.env.containsKey(x.name),
      ParenthesizedExpression() => scalar(x.expression),
      PrefixExpression() =>
        const {'!', '-'}.contains(x.operator.lexeme) && scalar(x.operand),
      BinaryExpression() => scalar(x.leftOperand) && scalar(x.rightOperand),
      ConditionalExpression() =>
        scalar(x.condition) &&
            scalar(x.thenExpression) &&
            scalar(x.elseExpression),
      _ => false,
    };
    if (!scalar(e)) {
      unsupported(
        clause?.offset ?? e.offset,
        '$name: expected a pure scalar expression.',
      );
    }
    return proof._eval(e, path, clause);
  }

  Iterable<(_Path, Integer)> _transition(
    _Reduction r,
    _Path p,
    Integer prior,
    Clause? c,
  ) sync* {
    if (r.element case final String row) p = p.bind(row, _x);
    if (r.accumulator case final String acc) p = p.bind(acc, prior);
    if (r.statement case final Statement s) {
      for (final q in _execute(s, p, r.accumulator!)) {
        yield (q, q.env[r.accumulator]! as Integer);
      }
    } else if (r.expression case final Expression e) {
      for (final (q, value) in _eval(e, p, c)) {
        if (r.bound == _Bound.count && r.accumulator == null) {
          yield (
            q,
            proof._bool(value, c?.offset ?? e.offset)
                ? prior + Integer.one
                : prior,
          );
        } else if (value is Integer) {
          yield (q, value);
        } else {
          unsupported(c?.offset ?? e.offset, 'Expected an integer fold step.');
        }
      }
    } else {
      final result = prior + (r.bound == _Bound.length ? Integer.one : _x);
      if (c == null) _checkRange(result, p, proof.node.offset);
      yield (p, result);
    }
  }

  void _checkRange(Integer n, _Path p, int offset) {
    if (p.assuming(n - _min + Integer.one) != null ||
        p.assuming(_max - n + Integer.one) != null) {
      throw Problem(
        offset,
        'possible_overflow',
        '$name: the update may overflow a signed 64-bit integer. Bound the list length and values.',
      );
    }
  }

  Iterable<_Path> _execute(Statement s, _Path p, String acc) sync* {
    if (--proof._context.budget < 0) {
      throw const Inconclusive('Too many induction paths.');
    }
    switch (s) {
      case Block():
        var paths = [p];
        for (final statement in s.statements) {
          paths = [for (final q in paths) ..._execute(statement, q, acc)];
        }
        for (final q in paths) {
          yield _Path({...p.env, acc: q.env[acc]!}, q.facts, p.decisions);
        }
      case IfStatement(caseClause: null):
        for (final (q, test) in _eval(s.expression, p, null)) {
          final branch = proof._bool(test, s.offset)
              ? s.thenStatement
              : s.elseStatement;
          if (branch == null) {
            yield q;
          } else {
            yield* _execute(branch, q, acc);
          }
        }
      case VariableDeclarationStatement(:final variables)
          when variables.isFinal &&
              !variables.isLate &&
              variables.variables.length == 1 &&
              [null, 'int', 'bool'].contains(variables.type?.toSource()):
        final local = variables.variables.single;
        final id = local.name.lexeme;
        if (p.env.containsKey(id) ||
            id == '_' ||
            id == list ||
            local.initializer == null) {
          unsupported(s.offset, 'Use a fresh initialized final local.');
        }
        for (final (q, v) in _eval(local.initializer!, p, null)) {
          yield q.bind(id, v);
        }
      case ExpressionStatement(:final expression):
        final old = p.env[acc]! as Integer;
        if (expression is AssignmentExpression &&
            _id(expression.leftHandSide, acc) &&
            const {'=', '+=', '-='}.contains(expression.operator.lexeme)) {
          for (final (q, v) in _eval(expression.rightHandSide, p, null)) {
            if (v is! Integer) {
              unsupported(s.offset, 'Expected an integer update.');
            }
            final next = switch (expression.operator.lexeme) {
              '+=' => old + v,
              '-=' => old - v,
              _ => v,
            };
            if (expression.operator.lexeme != '=') {
              _checkRange(next, q, s.offset);
            }
            yield q.bind(acc, next);
          }
        } else if (expression
            case PrefixExpression(:final operand, :final operator) ||
                PostfixExpression(:final operand, :final operator)
            when _id(operand, acc) &&
                const {'++', '--'}.contains(operator.lexeme)) {
          final next = operator.lexeme == '++'
              ? old + Integer.one
              : old - Integer.one;
          _checkRange(next, p, s.offset);
          yield p.bind(acc, next);
        } else {
          unsupported(s.offset, 'Only the accumulator may change.');
        }
      default:
        unsupported(
          s.offset,
          'Expected final locals, branches and accumulator updates.',
        );
    }
  }
}
