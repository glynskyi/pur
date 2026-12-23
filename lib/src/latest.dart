part of 'transformer.dart';

/// The scope names exact registrations. Restarting one subscription never
/// cancels a callback running under another `on<T>`.
void checkLatest(
  ClassDeclaration node,
  Clause clause,
  void Function(Problem) report,
) {
  final rule = parseContractExpression(clause.text);
  if (rule is! MethodInvocation ||
      rule.methodName.name != 'latest' ||
      rule.target != null ||
      rule.typeArguments != null ||
      rule.argumentList.arguments.isEmpty ||
      !rule.argumentList.arguments.every((a) => a is SimpleIdentifier)) {
    throw Problem(
      clause.offset,
      'invalid_contract',
      'Use @ensures latest(Load) or @ensures latest(Load, Refresh) on a Bloc.',
    );
  }
  final events = rule.argumentList.arguments
      .whereType<SimpleIdentifier>()
      .map((a) => a.name)
      .toSet();
  if (events.length != rule.argumentList.arguments.length) {
    throw Problem(
      clause.offset,
      'invalid_contract',
      'List each event only once.',
    );
  }
  final requests = _Requests(node);
  for (final event in events) {
    final call = _registration(node, clause, event);
    final policy = _transformer(call);
    final args = call.argumentList.arguments;
    if (args.length != (policy == null ? 1 : 2) ||
        args.first is NamedArgument ||
        policy != null &&
            (policy is! MethodInvocation ||
                !const {
                  'restartable',
                  'concurrent',
                }.contains(policy.methodName.name) ||
                policy.isNullAware ||
                policy.isCascaded ||
                policy.argumentList.arguments.isNotEmpty ||
                !_importsPolicy(node, policy))) {
      unsupported(
        call.offset,
        'Use the concurrent default or import concurrent() or restartable() from bloc_concurrency.',
      );
    }
    final restarts =
        policy is MethodInvocation && policy.methodName.name == 'restartable';
    final names = {
      'on',
      if (policy is MethodInvocation)
        policy.target?.toSource() ?? policy.methodName.name,
    };
    final members = <String>{};
    final handlers = _handlers(
      node,
      args.first.argumentExpression,
      members,
    ).toSet();
    node.root.accept(_Bindings(node, names, members));
    for (final handler in handlers) {
      _LatestFlow(
        'on<$event>',
        handler.emitter,
        restarts,
        events.length > 1,
        restarts && events.length == 1 ? null : requests.find(handler.body),
        report,
      ).check(handler.body);
    }
  }
  requests.check();
}

/// A matching import alone is insufficient if a declaration in this unit
/// hides the policy, its import prefix or Bloc.on.
final class _Bindings(
  final ClassDeclaration bloc,
  final Set<String> names,
  final Set<String> members,
) extends RecursiveAstVisitor<void> {
  void _check(String? name, AstNode node) {
    if (names.contains(name) ||
        node is! MethodDeclaration && members.contains(name)) {
      unsupported(
        node.offset,
        'Cannot verify a registration with a local declaration of $name.',
      );
    }
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    if (node == bloc) super.visitClassDeclaration(node);
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) =>
      _check(node.name.lexeme, node);

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) =>
      _check(node.name.lexeme, node);

  @override
  void visitVariableDeclaration(VariableDeclaration node) =>
      _check(node.name.lexeme, node);

  @override
  void visitFormalParameterList(FormalParameterList node) {
    for (final p in node.parameters) {
      _check(p.name?.lexeme, p);
    }
  }

  @override
  void visitDeclaredVariablePattern(DeclaredVariablePattern node) =>
      _check(node.name.lexeme, node);
}

typedef _Handler = ({String emitter, FunctionBody body});

_Handler _handler(
  FormalParameterList? parameters,
  FunctionBody body,
  int arity,
) {
  final params = parameters?.parameters;
  if (params == null ||
      params.length != arity ||
      params.any((p) => !p.isRequiredPositional || p.name == null) ||
      params.last.name!.lexeme == '_' ||
      body.isGenerator) {
    unsupported(
      body.offset,
      'Use positional parameters with the emitter last.',
    );
  }
  return (emitter: params.last.name!.lexeme, body: body);
}

/// Follow one returned future, including the common sealed-event dispatcher.
/// The emitter must be forwarded unchanged and in the last position.
Iterable<_Handler> _handlers(
  ClassDeclaration node,
  Expression callback,
  Set<String> members,
) sync* {
  _Handler member(SimpleIdentifier id, int arity) {
    members.add(id.name);
    final method = node.body.members
        .whereType<MethodDeclaration>()
        .where(
          (m) =>
              m.name.lexeme == id.name &&
              !m.isStatic &&
              !m.isGetter &&
              !m.isSetter,
        )
        .singleOrNull;
    if (method == null) {
      unsupported(id.offset, 'Use a handler defined directly on this Bloc.');
    }
    return _handler(method.parameters, method.body, arity);
  }

  final handler = switch (callback) {
    SimpleIdentifier() => member(callback, 2),
    FunctionExpression() => _handler(callback.parameters, callback.body, 2),
    _ => unsupported(
      callback.offset,
      'Pass an inline handler or method tear-off to on<T>.',
    ),
  };
  final body = handler.body;
  final returned = directReturn(body);
  final result = switch ((body, returned)) {
    (_, AwaitExpression(:final expression)) => expression,
    (
      BlockFunctionBody(
        block: Block(
          statements: [
            ExpressionStatement(expression: AwaitExpression(:final expression)),
          ],
        ),
      ),
      null,
    ) =>
      expression,
    _ => returned,
  };
  if (result == null ||
      (result is MethodInvocation &&
          result.methodName.name == handler.emitter)) {
    yield handler;
    return;
  }
  final arms = <Expression>[];
  if (result is SwitchExpression) {
    result.expression.accept(_Plain(handler.emitter));
    for (final arm in result.cases) {
      arm.guardedPattern.accept(_Plain(handler.emitter));
      arms.add(arm.expression);
    }
  } else {
    arms.add(result);
  }
  if (arms.isEmpty) {
    unsupported(result.offset, 'Expected at least one event handler.');
  }
  for (final arm in arms) {
    if (arm is! MethodInvocation ||
        arm.isCascaded ||
        (arm.realTarget != null && arm.realTarget is! ThisExpression) ||
        arm.methodName.name == handler.emitter) {
      unsupported(
        arm.offset,
        'Return a direct call to a Bloc method with the emitter last.',
      );
    }
    final args = arm.argumentList.arguments;
    if (args.isEmpty ||
        args.any((a) => a is NamedArgument) ||
        args.last.argumentExpression.toSource() != handler.emitter) {
      unsupported(
        arm.offset,
        'Forward the emitter as the final positional argument.',
      );
    }
    for (final arg in args.take(args.length - 1)) {
      arg.accept(_Plain(handler.emitter));
    }
    yield member(arm.methodName, args.length);
  }
}

/// One isolate runs synchronously up to an await. Any suspension allows
/// another request to overtake this one, even inside a fallback or catch.
enum _Step { idle, active, current, stale }

final class _LatestFlow(
  final String scope,
  final String emitter,
  final bool restarts,
  final bool multiple,
  final _Request? request,
  final void Function(Problem) report,
) {
  var _awaits = 0;
  bool _started = false;
  bool _publishes = false;

  void check(FunctionBody body) {
    const start = {_Step.idle};
    final paths = switch (body) {
      BlockFunctionBody() => _run(body.block, start),
      ExpressionFunctionBody() => _expression(body.expression, start),
      _ => unsupported(body.offset, 'Provide a concrete request handler.'),
    };
    _exit(body.endToken.offset, paths);
    if (request case final id?) {
      _onlyUses(body, id.local, id.localUses);
    }
    if (!_publishes) {
      unsupported(
        body.offset,
        '$scope: expected a direct emitter call after an await.',
      );
    }
  }

  void _exit(int offset, Set<_Step> paths) {
    if (paths.contains(_Step.idle) && (restarts || _started)) {
      final reason = restarts
          ? 'restartable() cancels the pending handler'
          : 'incrementing the request number invalidates pending responses';
      throw Problem(
        offset,
        'cancelled_request',
        '$scope: $reason before this path exits without awaiting or emitting. Filter skipped events before dispatch or before incrementing a shared request number.',
      );
    }
  }

  Set<_Step> _run(Statement statement, Set<_Step> paths) {
    if (paths.isEmpty) return {};
    switch (statement) {
      case Block():
        for (final child in statement.statements) {
          paths = _run(child, paths);
        }
        return paths;
      case IfStatement(caseClause: null):
        statement.expression.accept(_Plain(emitter));
        final matches = _started
            ? request?.matches(statement.expression)
            : null;
        final yes = <_Step>{}, no = <_Step>{};
        for (final step in paths) {
          if (matches == null || matches == (step != _Step.stale)) {
            yes.add(step);
          }
          if (matches == null || matches != (step != _Step.stale)) no.add(step);
        }
        final other = statement.elseStatement;
        return {
          ..._run(statement.thenStatement, yes),
          ...other == null ? no : _run(other, no),
        };
      case TryStatement(finallyBlock: null):
        final before = _awaits;
        final success = _run(statement.body, paths);
        // A synchronous error may also reach catch. This is an exceptional
        // exit, not an ordinary event skipped before any work.
        final failures = {
          for (final step in paths) step == _Step.idle ? _Step.active : step,
          if (_awaits > before) ..._resume(paths),
        };
        return {
          ...success,
          for (final handler in statement.catchClauses)
            ..._run(handler.body, failures),
        };
      case ReturnStatement(:final expression):
        _exit(
          statement.offset,
          expression == null ? paths : _expression(expression, paths),
        );
        return {};
      case VariableDeclarationStatement():
        if (statement == request?.declaration) {
          _started = true;
        }
        for (final variable in statement.variables.variables) {
          if (variable.initializer case final e?) {
            paths = _value(e, paths);
          }
        }
        return paths;
      case ExpressionStatement(:final expression):
        return _expression(expression, paths);
      case EmptyStatement():
        return paths;
      default:
        unsupported(
          statement.offset,
          '$scope: use direct awaits and emits, if/else, returns and try/catch.',
        );
    }
  }

  Set<_Step> _expression(Expression e, Set<_Step> paths) {
    if (e is MethodInvocation &&
        e.realTarget == null &&
        !e.isCascaded &&
        e.methodName.name == emitter &&
        e.argumentList.arguments.length == 1) {
      paths = _value(e.argumentList.arguments.single.argumentExpression, paths);
      _requireStart(e);
      if (paths.contains(_Step.stale) || paths.contains(_Step.current)) {
        _publishes = true;
        if ((!restarts || multiple) && paths.contains(_Step.stale)) {
          final hint = switch (request) {
            final id? =>
              'Check ${id.local} == ${id.field} on this path after the last await.',
            null when multiple => 'Separate on<T> registrations do not cancel each other. Use one shared request number.',
            null => 'Use restartable() or check the request number after the last await.',
          };
          report(
            Problem(
              e.offset,
              'stale_emit',
              '$scope: A awaits, B starts and finishes, then A can publish an older state here. $hint',
            ),
          );
        }
      }
      return {for (final p in paths) p == _Step.idle ? _Step.active : p};
    }
    return _value(e, paths);
  }

  void _requireStart(Expression e) {
    if (request != null && !_started) {
      unsupported(
        e.offset,
        'Increment the request number before the first await or emission.',
      );
    }
  }

  // A stale request can never become current again. A currently valid
  // request must recheck its number after every suspension.
  Set<_Step> _resume(Set<_Step> paths) => {
    if (paths.any((p) => p != _Step.stale)) _Step.current,
    _Step.stale,
  };

  Set<_Step> _value(Expression e, Set<_Step> paths) {
    if (e is AwaitExpression) {
      e.expression.accept(_Plain(emitter));
      _awaits++;
      _requireStart(e);
      return _resume(paths);
    }
    e.accept(_Plain(emitter));
    if (e is ThrowExpression || e is RethrowExpression) return {};
    return paths;
  }
}

/// Never treat a nested await, callback or escaped emitter as synchronous.
final class _Plain(final String emitter) extends RecursiveAstVisitor<void> {
  @override
  void visitAwaitExpression(AwaitExpression node) =>
      unsupported(node.offset, 'Extract the await into a local variable.');

  @override
  void visitFunctionExpression(FunctionExpression node) =>
      unsupported(node.offset, 'Keep request code outside nested callbacks.');

  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == emitter || node.name == 'emit') {
      final parent = node.parent;
      if (node.name == emitter &&
          parent is PrefixedIdentifier &&
          parent.prefix == node &&
          parent.identifier.name == 'isDone') {
        return;
      }
      unsupported(
        node.offset,
        'Call the handler emitter directly. Aliases, forwarding and Bloc.emit are unsupported.',
      );
    }
  }
}
