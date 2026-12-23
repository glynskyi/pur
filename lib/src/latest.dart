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
    for (final handler in _handlers(node, args.first.argumentExpression)) {
      _LatestFlow(
        'on<$event>',
        handler.emitter,
        restarts,
        events.length > 1,
        report,
      ).check(handler.body);
    }
  }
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
Iterable<_Handler> _handlers(ClassDeclaration node, Expression callback) sync* {
  _Handler member(SimpleIdentifier id, int arity) {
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
  final result = directReturn(handler.body);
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
enum _Step { idle, emitted, suspended }

final class _LatestFlow(
  final String scope,
  final String emitter,
  final bool restarts,
  final bool multiple,
  final void Function(Problem) report,
) {
  var _awaits = 0;
  bool _publishes = false;

  void check(FunctionBody body) {
    const start = {_Step.idle};
    final paths = switch (body) {
      BlockFunctionBody() => _run(body.block, start),
      ExpressionFunctionBody() => _expression(body.expression, start),
      _ => unsupported(body.offset, 'Provide a concrete request handler.'),
    };
    _exit(body.endToken.offset, paths);
    if (!_publishes) {
      unsupported(
        body.offset,
        '$scope: expected a direct emitter call after an await.',
      );
    }
  }

  void _exit(int offset, Set<_Step> paths) {
    if (restarts && paths.contains(_Step.idle)) {
      throw Problem(
        offset,
        'cancelled_request',
        '$scope: restartable() cancels the pending handler before this path exits without awaiting or emitting. Filter skipped events before dispatch or use a shared request number.',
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
        return {
          ..._run(statement.thenStatement, paths),
          ...switch (statement.elseStatement) {
            final other? => _run(other, paths),
            null => paths,
          },
        };
      case TryStatement(finallyBlock: null):
        final before = _awaits;
        final success = _run(statement.body, paths);
        // A synchronous error may also reach catch. This is an exceptional
        // exit, not an ordinary event skipped before any work.
        final failures = {
          for (final step in paths) step == _Step.idle ? _Step.emitted : step,
          if (_awaits > before) _Step.suspended,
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
      if (paths.contains(_Step.suspended)) {
        _publishes = true;
        if (!restarts || multiple) {
          final hint = multiple
              ? 'Separate on<T> registrations do not cancel each other. Use one shared request number.'
              : 'Use restartable() or check the request number after the last await.';
          report(
            Problem(
              e.offset,
              'stale_emit',
              '$scope: A awaits, B starts and finishes, then A can publish an older state here. $hint',
            ),
          );
        }
      }
      return {for (final p in paths) p == _Step.idle ? _Step.emitted : p};
    }
    return _value(e, paths);
  }

  Set<_Step> _value(Expression e, Set<_Step> paths) {
    if (e is AwaitExpression) {
      e.expression.accept(_Plain(emitter));
      _awaits++;
      return {_Step.suspended};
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
