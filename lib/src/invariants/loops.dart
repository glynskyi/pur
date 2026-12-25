part of 'verifier.dart';

// Over-approximate all supported scalar and list writes, including nested
// loops and updaters. The interpreter rejects unsupported side effects.
final class _Writes(final String? subject) extends RecursiveAstVisitor<void> {
  final names = <String>{};
  bool indexed = false, resizes = false;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    // A helper given the list can change both cells and length. Our call
    // rule only accepts an unaliased parameter as a list argument.
    final receivesList =
        node.realTarget == null &&
        node.argumentList.arguments.any(
          (a) =>
              a.argumentExpression is SimpleIdentifier &&
              a.argumentExpression.toSource() == subject,
        );
    if (receivesList ||
        const {'insert', 'removeAt'}.contains(node.methodName.name)) {
      resizes = true;
    }
    super.visitMethodInvocation(node);
  }

  void add(Expression e) {
    if (e is SimpleIdentifier) names.add(e.name);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) {
    if (node.leftHandSide is IndexExpression) indexed = true;
    add(node.leftHandSide);
    super.visitAssignmentExpression(node);
  }

  @override
  void visitPrefixExpression(PrefixExpression node) {
    if (const {'++', '--'}.contains(node.operator.lexeme)) add(node.operand);
    super.visitPrefixExpression(node);
  }

  @override
  void visitPostfixExpression(PostfixExpression node) {
    add(node.operand);
    super.visitPostfixExpression(node);
  }
}

extension _Loops on _Verifier {
  List<_State> exec(Statement stmt, _State s) {
    tick();
    switch (stmt) {
      case Block(:final statements):
        var states = [s];
        for (final st in statements) {
          states = [
            for (final path in states)
              if (path.jump == _Jump.normal) ...exec(st, path) else path,
          ];
          if (states.isEmpty) break;
        }
        return [for (final path in states) path.leave(s)];
      case VariableDeclarationStatement(:final variables):
        return [_declare(variables, s)];
      case ExpressionStatement(:final expression):
        return [_update(expression, s)];
      case IfStatement(
        caseClause: null,
        :final expression,
        :final thenStatement,
        :final elseStatement,
      ):
        final (next, value) = evaluate(expression, s);
        s = next;
        final test = boolean(
          value ?? reject(expression, 'Expected a condition.'),
          expression.offset,
        );
        final otherwise = s.assume(test.not);
        return [
          ...exec(thenStatement, s.assume(test)),
          if (elseStatement == null)
            otherwise
          else
            ...exec(elseStatement, otherwise),
        ];
      case ReturnStatement(:final expression):
        final (next, value) = expression == null
            ? (s, null)
            : evaluate(expression, s);
        finish(next, value, stmt.offset);
        return [];
      case BreakStatement(label: null):
        return [s.go(_Jump.stop)];
      case ContinueStatement(label: null):
        return [s.go(_Jump.next)];
      case WhileStatement(:final condition, :final body):
        return _loop(stmt, s, s, condition, body, const []);
      case ForStatement(awaitKeyword: null, :final forLoopParts, :final body):
        if (forLoopParts is ForParts && forLoopParts.condition != null) {
          final start = switch (forLoopParts) {
            ForPartsWithDeclarations(:final variables) => _declare(
              variables,
              s,
            ),
            ForPartsWithExpression(:final initialization) =>
              initialization == null ? s : _update(initialization, s),
            _ => reject(stmt, 'Use a scalar initializer.'),
          };
          return _loop(
            stmt,
            s,
            start,
            forLoopParts.condition!,
            body,
            forLoopParts.updaters,
          );
        }
        reject(stmt, 'Use a counted for loop with a condition.');
      case EmptyStatement():
        return [s];
      default:
        reject(stmt, 'Unsupported statement in loop proof.');
    }
  }

  _State _declare(VariableDeclarationList vars, _State s) {
    if (vars.lateKeyword != null) reject(vars, 'Loop locals must be eager.');
    for (final v in vars.variables) {
      final id = v.name.lexeme, expr = v.initializer;
      if (expr == null) {
        reject(v, 'Initialize loop locals at their declaration.');
      }
      freshName(id, v.offset, s);
      final Object value;
      if (listState && isCall(expr, 'removeAt')) {
        (s, value) = remove(expr as MethodInvocation, s);
      } else {
        final (next, result) = evaluate(expr, s);
        s = next;
        value = result ?? reject(expr, 'A void call has no value.');
      }
      if (listState && value is _ListInput) {
        reject(v, 'Use the list parameter directly. Aliases are unsupported.');
      }
      final projected = scalar(value);
      final type = vars.type?.toSource();
      if (type != null &&
          !(type == 'int' && projected is Linear ||
              type == 'bool' && projected is Fact ||
              value is _Item && type == value.list.element)) {
        reject(vars, 'Use int, bool or inferred locals.');
      }
      s = s.bind(id, value);
    }
    return s;
  }

  _State _update(Expression expr, _State s) {
    if (expr is MethodInvocation && expr.realTarget == null) {
      return invoke(expr, s).$1;
    }
    if (listState && expr is MethodInvocation) {
      if (isCall(expr, 'insert')) return insert(expr, s);
      if (isCall(expr, 'removeAt')) return remove(expr, s).$1;
    }
    if (listState &&
        expr is AssignmentExpression &&
        expr.leftHandSide is IndexExpression) {
      return store(expr.leftHandSide as IndexExpression, expr, s);
    }
    Object rhsValue(Expression e) {
      final (next, value) = evaluate(e, s);
      s = next;
      return value ?? reject(e, 'A void call has no value.');
    }

    final (target, op, raw) = switch (expr) {
      AssignmentExpression(
        :final leftHandSide,
        :final operator,
        :final rightHandSide,
      ) =>
        (leftHandSide, operator.lexeme, rhsValue(rightHandSide)),
      PrefixExpression(:final operand, :final operator) ||
      PostfixExpression(
        :final operand,
        :final operator,
      ) => (operand, operator.lexeme, one),
      _ => reject(
        expr,
        'Use a separate local assignment or increment. Calls and side effects are unsupported.',
      ),
    };
    if (target is! SimpleIdentifier || inputs.containsKey(target.name)) {
      reject(target, 'Only local variables may change.');
    }
    final id = target.name;
    final old = scalar(s.env[id] ?? reject(target, 'Use a declared local.'));
    final rhs = scalar(raw);
    if (old is Fact && rhs is Fact && op == '=') return s.bind(id, raw);
    if (old is! Linear || rhs is! Linear) {
      reject(expr, 'Expected a scalar local update.');
    }
    final x = switch (op) {
      '=' => rhs,
      '++' || '+=' => old + rhs,
      '--' || '-=' => old - rhs,
      _ => reject(expr, 'Use =, +=, -=, ++ or --.'),
    };
    return s.bind(id, op == '=' ? raw : checked(x, s, expr.offset));
  }

  List<_State> _loop(
    Statement stmt,
    _State outer,
    _State entry,
    Expression guard,
    Statement body,
    List<Expression> updates,
  ) {
    final clauses = rules[stmt.offset] ?? const [];
    final invariants = clauses.where((c) => c.kind == 'invariant').toList();
    final decreases = clauses.where((c) => c.kind == 'decreases').toList();
    if (invariants.isEmpty) {
      fail(
        stmt.offset,
        'missing_invariant',
        'Add @invariant before each loop in this function.',
      );
    }
    if (decreases.length > 1) {
      fail(
        decreases.last.offset,
        'invalid_contract',
        'Use one @decreases per loop.',
      );
    }
    final measure = decreases.firstOrNull ?? _infer(guard);
    Linear rank(_State s) =>
        integer(eval(parse(measure), s, measure), measure.offset);
    void establish(_State s, bool initial) {
      for (final c in invariants) {
        prove(
          s,
          condition(c, s),
          c.offset,
          initial ? 'invariant_entry' : 'invariant_step',
          'Cannot establish ${c.text} ${initial ? "on entry" : "after an iteration"}.',
        );
      }
    }

    establish(entry, true);

    // Generalize exactly the locals potentially modified on a back edge.
    // Old path constraints still describe the entry values, never the fresh
    // ones. No bound on the number of iterations is used.
    final writes = _Writes(listState ? subject : null);
    body.accept(writes);
    for (final e in updates) {
      e.accept(writes);
    }
    var head = entry;
    final mutates = listState && (writes.indexed || writes.resizes);
    if (mutates) {
      // Never reuse the entry cells at an arbitrary iteration. Preserve the
      // total change only if every back edge will be checked against it.
      final list = entry.env[subject]! as _ListInput;
      final length = writes.resizes && !preserve ? fresh() : list.length;
      head = head
          .bind(
            subject,
            _ListInput(
              subject,
              list.element,
              length,
              '@${symbols++}',
              preserve ? list.delta : fresh(),
            ),
          )
          .assume(le(zero, length).and(le(length, highest)));
    }
    for (final id in writes.names) {
      if (!entry.env.containsKey(id)) continue;
      final value = scalar(entry.env[id]!);
      if (inputs.containsKey(id) || value is! Linear && value is! Fact) {
        reject(stmt, 'Only scalar locals may change.');
      }
      head = symbolic(head, id, value is Fact);
    }
    for (final c in invariants) {
      head = head.assume(condition(c, head));
    }
    final test = boolean(eval(guard, head), guard.offset);
    final exits = [head.assume(test.not).leave(outer)];
    final active = head.assume(test);
    final before = rank(active);
    prove(
      active,
      le(zero, before),
      measure.offset,
      'negative_measure',
      'The measure ${measure.text} may start an iteration below zero.',
    );
    for (var path in exec(body, active)) {
      if (path.jump == _Jump.stop) {
        exits.add(path.go(_Jump.normal).leave(outer));
        continue;
      }
      path = path.go(_Jump.normal).leave(entry);
      for (final change in updates) {
        path = _update(change, path);
      }
      if (mutates && preserve) {
        provePermutation(
          path,
          entry.env[subject]! as _ListInput,
          stmt.offset,
          step: true,
        );
      }
      establish(path, false);
      prove(
        path,
        lt(rank(path), before),
        measure.offset,
        'no_progress',
        'The measure ${measure.text} must strictly decrease on every continuing path.',
      );
    }
    reports[stmt.offset] = LoopProof(
      declaration: name,
      loop: rules.keys.toList().indexOf(stmt.offset) + 1,
      invariants: [for (final c in invariants) c.text],
      decreases: measure.text,
      inferred: decreases.isEmpty,
    );
    return exits;
  }

  Clause _infer(Expression guard) {
    if (guard is ParenthesizedExpression) return _infer(guard.expression);
    if (guard is BinaryExpression) {
      final op = guard.operator.lexeme;
      if (op == '&&') return _infer(guard.leftOperand);
      if (const {'<', '>', '<=', '>='}.contains(op)) {
        final a = guard.leftOperand.toSource(),
            b = guard.rightOperand.toSource();
        final (hi, lo) = op.startsWith('>') ? (a, b) : (b, a);
        return Clause(
          guard.offset,
          'decreases',
          '($hi) - ($lo)${op.endsWith("=") ? " + 1" : ""}',
        );
      }
    }
    fail(
      guard.offset,
      'missing_decreases',
      'Add @decreases with a nonnegative integer measure.',
    );
  }
}
