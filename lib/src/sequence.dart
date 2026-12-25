import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'case_rule.dart';
import 'clause.dart';
import 'decisions.dart';
import 'imports.dart';
import 'invariants/logic.dart' as logic;
import 'invocations.dart';
import 'linear.dart';
import 'report.dart';

part 'expanded.dart';
part 'failure.dart';
part 'flow.dart';
part 'membership.dart';
part 'mapping.dart';
part 'storage.dart';
part 'success.dart';
part 'reply.dart';

final _step = RegExp(r'^(?:await )?[a-zA-Z_$][\w$]*(?:\.[a-zA-Z_$][\w$]*)*$');

String _name(MethodInvocation call) {
  final target = call.realTarget;
  return [
    if (target != null) target.toSource(),
    call.methodName.name,
  ].join('.');
}

Expression _unwrap(Expression e) =>
    e is ParenthesizedExpression ? _unwrap(e.expression) : e;

bool _setup(Statement statement) => switch (statement) {
  ExpressionStatement(:final expression) =>
    expression is! ThrowExpression && expression is! RethrowExpression,
  VariableDeclarationStatement(:final variables) => !variables.isLate,
  EmptyStatement() => true,
  _ => false,
};

final class _Calls(final Set<String> watched)
    extends RecursiveAstVisitor<void> {
  final found = <MethodInvocation>[];
  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (watched.contains(_name(node))) found.add(node);
    super.visitMethodInvocation(node);
  }
}

/// Join paths with identical progress and bindings after each branch.
final class Sequence(
  final String name,
  final Clause clause, {
  final bool allowResultWrapper = false,
}) {
  late final _inTry = clause.text.startsWith('try ');
  late final steps = _parseSteps(
    _inTry ? clause.text.substring(4).trimLeft() : clause.text,
    clause.offset,
  );
  late final watched = {
    for (final s in steps)
      if (s.valueLabel == null) s.target,
  };
  bool _hasExit = false;

  void check(FunctionBody body) {
    final yields = steps.any((s) => s.valueLabel != null && !s.returned);
    if (body.isGenerator != yields ||
        (body.isGenerator && (!body.isAsynchronous || _inTry))) {
      unsupported(
        body.offset,
        'Use explicit yield steps with an async* body, outside try.',
      );
    }
    if (_inTry) {
      if (body is! BlockFunctionBody ||
          body.block.statements.lastOrNull is! TryStatement) {
        unsupported(body.offset, 'Use @sequence try with a final try/catch.');
      }
      final statements = body.block.statements;
      final attempt = statements.last as TryStatement;
      if (attempt.finallyBlock != null || attempt.catchClauses.isEmpty) {
        unsupported(
          attempt.offset,
          'Use a terminal try/catch without finally.',
        );
      }
      // The contract is scoped to the try body. Allow setup and guard
      // returns but reject ambiguous targets or an unconditional early exit.
      for (final prefix in statements.take(statements.length - 1)) {
        switch (prefix) {
          case _ when _setup(prefix):
          case IfStatement(
                caseClause: null,
                thenStatement: Block(:final statements),
                elseStatement: null,
              )
              when statements.every(_setup):
          case IfStatement(
            thenStatement: ReturnStatement(),
            elseStatement: null,
          ):
            break;
          default:
            unsupported(
              prefix.offset,
              'Use only setup or a guard return before the final try.',
            );
        }
      }
      checkBlock(attempt.body);
      return;
    }
    switch (body) {
      case BlockFunctionBody(:final block):
        checkBlock(block);
      case ExpressionFunctionBody(:final expression):
        _exit(_advance(expression, _start, isReturn: true), expression.offset);
      default:
        unsupported(body.offset, '$name: provide a function body.');
    }
  }

  void checkBlock(Block block) {
    _exit(_run(block, _start), block.rightBracket.offset);
    if (!_hasExit) {
      throw Problem(
        clause.offset,
        'sequence_failed',
        '$name: no normal exit to check.',
      );
    }
  }

  void _exit(Set<_Cursor> positions, int offset) {
    for (final cursor in positions) {
      final n = cursor.next;
      if (n != steps.length) {
        throw Problem(
          offset,
          'sequence_failed',
          '$name: a path exits before "${steps[n].source}". Expected ${clause.text}.',
        );
      }
      _hasExit = true;
    }
  }

  Set<_Cursor> _run(Statement stmt, Set<_Cursor> positions) {
    if (positions.isEmpty) return {};
    switch (stmt) {
      case Block(:final statements):
        var current = positions;
        for (final child in statements) {
          current = _run(child, current);
        }
        return current;
      case IfStatement(caseClause: null):
        _rejectNested(stmt.expression);
        final joined = {
          ..._run(stmt.thenStatement, positions),
          ...(stmt.elseStatement == null
              ? positions
              : _run(stmt.elseStatement!, positions)),
        };
        if (joined.length > 256) {
          unsupported(stmt.offset, 'Too many distinct sequence paths.');
        }
        return joined;
      case ReturnStatement(:final expression):
        if (expression is ThrowExpression) {
          _rejectNested(expression);
        } else {
          _exit(
            expression == null
                ? positions
                : _advance(expression, positions, isReturn: true),
            stmt.offset,
          );
        }
        return {};
      case YieldStatement(:final expression):
        if (stmt.star != null) {
          unsupported(stmt.offset, 'Cannot follow yield*.');
        }
        _rejectNested(expression);
        return _publish(expression, positions, returning: false);
      case ExpressionStatement(:final expression):
        if (expression is ThrowExpression || expression is RethrowExpression) {
          _rejectNested(expression);
          return {};
        }
        return _advance(expression, positions);
      case VariableDeclarationStatement(:final variables)
          when !variables.isLate:
        var current = positions;
        for (final v in variables.variables) {
          if (v.initializer case final expr?) {
            current = _advance(expr, current, local: v);
          }
        }
        return current;
      case EmptyStatement():
        return positions;
      default:
        unsupported(
          stmt.offset,
          '$name: sequence supports direct calls, eager locals, if/else, return and throw.',
        );
    }
  }

  Set<_Cursor> _publish(
    Expression expression,
    Set<_Cursor> positions, {
    required bool returning,
  }) {
    final action = returning ? 'return' : 'yield';
    final value = _unwrap(expression);
    final result = <_Cursor>{};
    for (final cursor in positions) {
      final n = cursor.next;
      final step = n < steps.length ? steps[n] : null;
      final label = step?.valueLabel;
      if (label == null || step!.returned != returning) {
        throw Problem(
          expression.offset,
          'sequence_failed',
          '$name: expected "${step?.source ?? 'no more steps'}", found $action.',
        );
      }
      if (value is! SimpleIdentifier ||
          !_refersTo(value, cursor.bindings[label]!)) {
        throw Problem(
          expression.offset,
          'argument_mismatch',
          '$name: expected $action of the value bound to "$label".',
        );
      }
      result.add((next: n + 1, bindings: cursor.bindings));
    }
    return result;
  }

  void _rejectNested(Expression e, [Expression? allowed]) {
    final calls = _Calls(watched);
    e.accept(calls);
    for (final call in calls.found) {
      if (call != allowed || call.isNullAware || call.isCascaded) {
        unsupported(
          call.offset,
          '$name: put ${_name(call)} in a direct, unconditional call expression.',
        );
      }
    }
  }

  Set<_Cursor> _advance(
    Expression expr,
    Set<_Cursor> positions, {
    bool isReturn = false,
    VariableDeclaration? local,
  }) {
    final root = _unwrap(expr);
    final call = root is AwaitExpression ? _unwrap(root.expression) : root;
    // A single eager argument of a direct result wrapper is evaluated
    // before returning. A null-aware wrapper may skip it entirely.
    if (isReturn &&
        allowResultWrapper &&
        invocationName(root) != null &&
        !watched.contains(invocationName(root))) {
      final arguments = switch (root) {
        MethodInvocation(target: null, :final argumentList) => argumentList,
        DotShorthandInvocation(:final argumentList) => argumentList,
        _ => null,
      };
      if (arguments != null && arguments.arguments.length == 1) {
        final inner = _unwrap(arguments.arguments.single.argumentExpression);
        if (inner is AwaitExpression) return _advance(inner, positions);
      }
    }
    _rejectNested(root, call);
    if (isReturn && steps.last.returned && steps.last.valueLabel != null) {
      return _publish(root, positions, returning: true);
    }
    if (call is! MethodInvocation || !watched.contains(_name(call))) {
      return positions;
    }
    final actual = [
      if (root is AwaitExpression) 'await',
      _name(call),
    ].join(' ');
    final advanced = <_Cursor>{};
    for (final cursor in positions) {
      final n = cursor.next;
      final step = n < steps.length ? steps[n] : null;
      if (step == null ||
          (step.returned && !isReturn) ||
          step.target != _name(call) ||
          step.awaited != (root is AwaitExpression)) {
        final expected = step?.source ?? 'no further tracked calls';
        throw Problem(
          root.offset,
          'sequence_failed',
          '$name: expected "$expected", found "$actual". Sequence is ${clause.text}.',
        );
      }
      var bindings = cursor.bindings;
      if (step.pattern case final pattern?) {
        if (!_match(pattern, call, bindings)) {
          throw Problem(
            call.offset,
            'argument_mismatch',
            '$name: expected "${step.source}". Check the arguments passed to ${step.target}.',
          );
        }
      }
      if (step.capture case final label?) {
        if (local == null || !_immutable(local) || local.name.lexeme == '_') {
          throw Problem(
            call.offset,
            'binding_failed',
            '$name: store ${step.target} in an eager final local to bind "$label".',
          );
        }
        bindings = {...bindings, label: local};
      }
      advanced.add((next: n + 1, bindings: bindings));
    }
    return advanced;
  }
}

/// Check all occurrences, including conditional work and error cleanup. An
/// await owned by a nested callback says nothing about its enclosing future.
void checkAwaits(String name, Clause clause, FunctionBody body) {
  if (clause.text.contains('->')) {
    _checkCallback(name, clause, body);
    return;
  }
  final names = clause.text.split(',').map((s) => s.trim()).toSet();
  if (names.any((s) => !_step.hasMatch(s) || s.startsWith('await '))) {
    throw Problem(
      clause.offset,
      'invalid_contract',
      'Use @awaits with call names, e.g. @awaits api.save, cache.put',
    );
  }
  final calls = _Calls(names);
  body.accept(calls);
  final missing = {...names};
  for (final call in calls.found) {
    final target = _name(call);
    missing.remove(target);
    if (!_joined(call, body)) {
      throw Problem(
        call.offset,
        'awaits_failed',
        '$name: directly await $target in the annotated function, including error paths.',
      );
    }
  }
  if (missing.isNotEmpty) {
    throw Problem(
      clause.offset,
      'awaits_failed',
      '$name: no direct call to ${missing.join(", ")}.',
    );
  }
}

bool _joined(
  MethodInvocation call,
  FunctionBody body, {
  bool allowReturn = false,
}) {
  if (call.thisOrAncestorOfType<FunctionBody>() != body ||
      call.isCascaded ||
      call.isNullAware) {
    return false;
  }
  AstNode root = call;
  while (root.parent is ParenthesizedExpression) {
    root = root.parent!;
  }
  if (root.parent is AwaitExpression) return true;
  if (!allowReturn ||
      body.isGenerator ||
      root.parent is! ReturnStatement &&
          root.parent is! ExpressionFunctionBody) {
    return false;
  }
  final declaration = body.parent;
  final type = switch (declaration) {
    MethodDeclaration(:final returnType) => returnType,
    FunctionExpression(parent: FunctionDeclaration(:final returnType)) =>
      returnType,
    _ => null,
  };
  return type is NamedType &&
      type.name.lexeme == 'Future' &&
      type.question == null;
}

/// The author names a wrapper which waits for its callback, e.g.
/// `@awaits lock.synchronized -> store.write`. Check both edges and reject
/// a second write outside the callback, even if it is awaited there.
void _checkCallback(String name, Clause clause, FunctionBody body) {
  final chain = clause.text.split('->').map((part) => part.trim()).toList();
  if (chain.length != 2 ||
      chain.first == chain.last ||
      !chain.every(_identifier.hasMatch)) {
    throw Problem(
      clause.offset,
      'invalid_contract',
      'Use @awaits wrapper.call -> store.write with two different call names.',
    );
  }
  final outer = chain.first, inner = chain.last;
  Never fail(int at, String reason) =>
      throw Problem(at, 'awaits_failed', '$name: $reason');
  final calls = _Calls({outer, inner});
  body.accept(calls);
  final wrappers = calls.found.where((call) => _name(call) == outer);
  if (wrappers.isEmpty) fail(clause.offset, 'No direct call to $outer.');
  final callbacks = <FunctionBody, bool>{};
  for (final wrapper in wrappers) {
    if (!_joined(wrapper, body, allowReturn: true)) {
      fail(wrapper.offset, 'Await $outer or return its Future directly.');
    }
    final args = wrapper.argumentList.arguments;
    if (args case [FunctionExpression(:final parameters, :final body)]
        when parameters?.parameters.isEmpty == true &&
            body.isAsynchronous &&
            !body.isGenerator) {
      callbacks[body] = false;
    } else {
      unsupported(
        wrapper.offset,
        'Pass one inline () async callback to $outer.',
      );
    }
  }
  for (final call in calls.found.where((call) => _name(call) == inner)) {
    final owner = call.thisOrAncestorOfType<FunctionBody>();
    if (owner == null ||
        !callbacks.containsKey(owner) ||
        !_joined(call, owner)) {
      fail(call.offset, 'Directly await $inner inside the $outer callback.');
    }
    callbacks[owner] = true;
  }
  for (final callback in callbacks.entries) {
    if (!callback.value) {
      fail(callback.key.offset, 'Missing await $inner inside $outer.');
    }
  }
}
