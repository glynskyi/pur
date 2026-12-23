import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'clause.dart';
import 'invocations.dart';

final _stateName = RegExp('^\\.?$callPath\$');

/// Collect explicit state traces. A terminal try starts two independent
/// analyses from the same prefix. Within its success arm only the final
/// statement can emit, so a failed read cannot inherit a success state.
final class Emissions(final String name) {
  final _success = <String>{};
  final _failure = <String>{};

  void check(FunctionBody body, List<Clause> clauses) {
    if (body.isGenerator) {
      unsupported(body.offset, 'Cannot follow generator emissions.');
    }
    Clause? success, failure;
    for (final clause in clauses) {
      if (clause.text.startsWith('catch ')) {
        if (failure != null) _duplicate(clause);
        failure = clause;
      } else {
        if (success != null) _duplicate(clause);
        success = clause;
      }
    }
    if (success == null) {
      throw Problem(
        clauses.first.offset,
        'invalid_contract',
        'Add @emits for the normal path.',
      );
    }
    var hasCatch = false;
    switch (body) {
      case ExpressionFunctionBody(:final expression):
        _success.addAll(_advance(expression, {''}));
      case BlockFunctionBody(:final block):
        final statements = block.statements;
        if (statements.lastOrNull case final TryStatement attempt) {
          hasCatch = true;
          if (attempt.finallyBlock != null || attempt.catchClauses.isEmpty) {
            unsupported(
              attempt.offset,
              'Use a terminal try/catch without finally.',
            );
          }
          final prefix = _block(statements.take(statements.length - 1), {
            '',
          }, _success);
          if (prefix.isEmpty) unsupported(attempt.offset, 'Unreachable try.');
          final arm = attempt.body.statements;
          for (final statement in arm.take(arm.isEmpty ? 0 : arm.length - 1)) {
            statement.accept(_NoEmitter());
          }
          if (arm.isNotEmpty && arm.last is! ExpressionStatement) {
            arm.last.accept(_NoEmitter());
          }
          _success.addAll(_block(arm, prefix, _success));
          for (final handler in attempt.catchClauses) {
            _failure.addAll(_block(handler.body.statements, prefix, _failure));
          }
        } else {
          _success.addAll(_block(statements, {''}, _success));
        }
      default:
        unsupported(body.offset, '$name: provide a function body.');
    }
    if (hasCatch != (failure != null)) {
      throw Problem(
        clauses.first.offset,
        'invalid_contract',
        hasCatch
            ? 'Document caught paths with @emits catch State or @emits catch none.'
            : '@emits catch requires a terminal try/catch.',
      );
    }
    _compare(success, success.text, _success, 'normal');
    if (failure != null) {
      _compare(failure, failure.text.substring(6), _failure, 'catch');
    }
  }

  Never _duplicate(Clause clause) => throw Problem(
    clause.offset,
    'invalid_contract',
    'Use one @emits per path kind. Separate alternatives with |.',
  );

  void _compare(Clause clause, String text, Set<String> actual, String kind) {
    final expected = <String>{};
    for (final option in text.split('|')) {
      final states = option.split('->').map((s) => s.trim()).toList();
      if (!states.every(_stateName.hasMatch) ||
          states.length > 1 && states.contains('none')) {
        throw Problem(
          clause.offset,
          'invalid_contract',
          'Use @emits Loading -> Ready or @emits none.',
        );
      }
      expected.add(states.join(' -> '));
    }
    final seen = actual.map((trace) => trace.isEmpty ? 'none' : trace).toSet();
    if (seen.length != expected.length || !seen.containsAll(expected)) {
      throw Problem(
        clause.offset,
        'emits_failed',
        '$name ($kind): expected ${expected.join(" | ")}, found ${seen.isEmpty ? "no normal exit" : seen.join(" | ")}.',
      );
    }
  }

  Set<String> _block(
    Iterable<Statement> statements,
    Set<String> active,
    Set<String> exits,
  ) {
    var paths = active;
    for (final statement in statements) {
      if (paths.isEmpty) break;
      paths = _run(statement, paths, exits);
      if (paths.length + exits.length > 256) {
        unsupported(statement.offset, 'Too many distinct emission paths.');
      }
    }
    return paths;
  }

  Set<String> _run(Statement statement, Set<String> paths, Set<String> exits) {
    switch (statement) {
      case Block(:final statements):
        return _block(statements, paths, exits);
      case IfStatement(caseClause: null):
        statement.expression.accept(_NoEmitter());
        return {
          ..._run(statement.thenStatement, paths, exits),
          ...(statement.elseStatement == null
              ? paths
              : _run(statement.elseStatement!, paths, exits)),
        };
      case ReturnStatement(:final expression):
        exits.addAll(expression == null ? paths : _advance(expression, paths));
        return {};
      case ExpressionStatement(:final expression):
        return _advance(expression, paths);
      case VariableDeclarationStatement() || EmptyStatement():
        statement.accept(_NoEmitter());
        return paths;
      default:
        unsupported(
          statement.offset,
          '$name: use direct emissions, if/else, returns or one terminal try/catch.',
        );
    }
  }

  Set<String> _advance(Expression e, Set<String> paths) {
    if (e is MethodInvocation &&
        e.methodName.name == 'emit' &&
        e.realTarget == null &&
        !e.isCascaded) {
      final arguments = e.argumentList.arguments;
      e.argumentList.accept(_NoEmitter());
      if (arguments.length == 1) {
        final state = invocationName(arguments.single.argumentExpression);
        if (state != null && _stateName.hasMatch(state) && state != 'none') {
          return {
            for (final path in paths) path.isEmpty ? state : '$path -> $state',
          };
        }
      }
      unsupported(
        e.offset,
        '$name: use emit(State(...)) with a named state constructor.',
      );
    }
    e.accept(_NoEmitter());
    if (e is ThrowExpression || e is RethrowExpression) return {};
    return paths;
  }
}

final class _NoEmitter extends RecursiveAstVisitor<void> {
  @override
  void visitSimpleIdentifier(SimpleIdentifier node) {
    if (node.name == 'emit') {
      unsupported(
        node.offset,
        'Keep emit calls direct and place only the final success emission inside try.',
      );
    }
  }
}
