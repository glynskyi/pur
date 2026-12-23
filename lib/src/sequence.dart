import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'clause.dart';
import 'invocations.dart';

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

final class _Calls(final Set<String> watched)
    extends RecursiveAstVisitor<void> {
  final found = <MethodInvocation>[];
  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (watched.contains(_name(node))) found.add(node);
    super.visitMethodInvocation(node);
  }
}

/// Interpret a statement as a transition between sets of prefix lengths.
/// Joining equal prefixes after a branch avoids enumerating entire traces.
final class Sequence(
  final String name,
  final Clause clause, {
  final bool allowResultWrapper = false,
}) {
  late final steps = clause.text.split('->').map((s) => s.trim()).toList();
  late final watched = steps.map((s) => s.replaceFirst('await ', '')).toSet();
  bool _hasExit = false;

  void check(FunctionBody body) {
    if (!steps.every(_step.hasMatch)) {
      throw Problem(
        clause.offset,
        'invalid_contract',
        'Write a sequence of call names, e.g. await api.save -> emit.',
      );
    }
    if (body.isGenerator) {
      unsupported(body.offset, 'Generators can stop at a yield.');
    }
    switch (body) {
      case BlockFunctionBody(:final block):
        checkBlock(block);
      case ExpressionFunctionBody(:final expression):
        _exit(_advance(expression, {0}), expression.offset);
      default:
        unsupported(body.offset, '$name: provide a function body.');
    }
  }

  void checkBlock(Block block) {
    _exit(_run(block, {0}), block.rightBracket.offset);
    if (!_hasExit) {
      throw Problem(
        clause.offset,
        'sequence_failed',
        '$name: no normal exit to check.',
      );
    }
  }

  void _exit(Set<int> positions, int offset) {
    for (final n in positions) {
      if (n != steps.length) {
        throw Problem(
          offset,
          'sequence_failed',
          '$name: a path exits before "${steps[n]}". Expected ${clause.text}.',
        );
      }
      _hasExit = true;
    }
  }

  Set<int> _run(Statement stmt, Set<int> positions) {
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
        return {
          ..._run(stmt.thenStatement, positions),
          ...(stmt.elseStatement == null
              ? positions
              : _run(stmt.elseStatement!, positions)),
        };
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
          if (v.initializer case final expr?) current = _advance(expr, current);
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

  Set<int> _advance(
    Expression expr,
    Set<int> positions, {
    bool isReturn = false,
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
    if (call is! MethodInvocation || !watched.contains(_name(call))) {
      return positions;
    }
    final actual = [
      if (root is AwaitExpression) 'await',
      _name(call),
    ].join(' ');
    for (final n in positions) {
      if (n == steps.length || steps[n] != actual) {
        final expected = n == steps.length
            ? 'no further tracked calls'
            : steps[n];
        throw Problem(
          root.offset,
          'sequence_failed',
          '$name: expected "$expected", found "$actual". Sequence is ${clause.text}.',
        );
      }
    }
    return {for (final n in positions) n + 1};
  }
}

/// Check all occurrences, including conditional work and error cleanup. An
/// await owned by a nested callback says nothing about its enclosing future.
void checkAwaits(String name, Clause clause, FunctionBody body) {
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
    AstNode parent = call;
    while (parent.parent is ParenthesizedExpression) {
      parent = parent.parent!;
    }
    if (parent.parent is! AwaitExpression ||
        call.thisOrAncestorOfType<FunctionBody>() != body ||
        call.isCascaded ||
        call.isNullAware) {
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
