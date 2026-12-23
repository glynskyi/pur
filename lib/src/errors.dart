import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'clause.dart';
import 'sequence.dart';

const _path = r'[a-zA-Z_$][\w$]*(?:\.[a-zA-Z_$][\w$]*)*';
final _policy = RegExp(
  '^($_path) from ($_path) -> (rethrow|(?:return|throw) $_path)\$',
);

/// Check a specific async call and the exits of its typed handler. No claims
/// are made about the exceptions that other calls or constructors can raise.
final class ErrorPolicy(final String name, final Clause clause) {
  late final String expected;

  void check(FunctionBody body) {
    final policy = _policy.firstMatch(clause.text);
    if (policy == null) {
      throw Problem(
        clause.offset,
        'invalid_contract',
        'Use @contract on ExceptionType from api.call -> return Failure, throw DomainError or rethrow.',
      );
    }
    final type = policy[1]!, call = policy[2]!;
    expected = policy[3]!;
    if (body is! BlockFunctionBody ||
        !body.isAsynchronous ||
        body.isGenerator ||
        body.block.statements.length != 1 ||
        body.block.statements.first is! TryStatement) {
      unsupported(
        body.offset,
        '$name: use one outer try in an async function.',
      );
    }
    final guarded = body.block.statements.single as TryStatement;
    if (guarded.finallyBlock != null) {
      unsupported(
        guarded.finallyBlock!.offset,
        '$name: finally can override a handler exit.',
      );
    }

    // Making the await part of the contract catches "return api.fetch()"
    // bypassing the handler even when the declared return type is unchanged.
    Sequence(
      name,
      Clause(clause.offset, 'sequence', 'await $call'),
    ).checkBlock(guarded.body);
    for (final handler in guarded.catchClauses) {
      final caught = handler.exceptionType?.toSource();
      if (caught == type) {
        if (_fallsThrough(handler.body)) {
          _wrong(handler.body.rightBracket.offset, 'fallthrough');
        }
        return;
      }
      if (caught == null ||
          const {'Object', 'Exception', 'dynamic'}.contains(caught)) {
        break;
      }
    }
    throw Problem(
      clause.offset,
      'handler_failed',
      '$name: expected an explicit on $type handler for $call before any catch-all.',
    );
  }

  Never _wrong(int offset, String actual) => throw Problem(
    offset,
    'handler_failed',
    '$name: expected "$expected" in the handler, found "$actual".',
  );

  // Every reachable explicit exit must have the specified form.
  bool _fallsThrough(Statement statement) {
    switch (statement) {
      case Block(:final statements):
        for (final child in statements) {
          if (!_fallsThrough(child)) return false;
        }
        return true;
      case IfStatement(caseClause: null):
        statement.expression.accept(_NoThrows());
        final thenFalls = _fallsThrough(statement.thenStatement);
        final elseFalls =
            statement.elseStatement == null ||
            _fallsThrough(statement.elseStatement!);
        return thenFalls || elseFalls;
      case ReturnStatement(:final expression):
        _terminal('return', expression, statement.offset);
        return false;
      case ExpressionStatement(expression: RethrowExpression()):
        if (expected != 'rethrow') _wrong(statement.offset, 'rethrow');
        return false;
      case ExpressionStatement(expression: ThrowExpression(:final expression)):
        _terminal('throw', expression, statement.offset);
        return false;
      case VariableDeclarationStatement() ||
          ExpressionStatement() ||
          EmptyStatement():
        statement.accept(_NoThrows());
        return true;
      default:
        unsupported(
          statement.offset,
          '$name: use direct handler exits and if/else branches.',
        );
    }
  }

  void _terminal(String kind, Expression? expression, int offset) {
    expression?.accept(_NoThrows());
    final target = switch (expression) {
      MethodInvocation(
        isNullAware: false,
        isCascaded: false,
        :final target,
        :final methodName,
      ) =>
        [if (target != null) target.toSource(), methodName.name].join('.'),
      InstanceCreationExpression(:final constructorName) => [
        if (constructorName.type.importPrefix case final prefix?)
          prefix.name.lexeme,
        constructorName.type.name.lexeme,
        if (constructorName.name case final id?) id.name,
      ].join('.'),
      _ => null,
    };
    if (target == null || '$kind $target' != expected) {
      _wrong(offset, '$kind ${expression?.toSource() ?? ""}'.trim());
    }
  }
}

final class _NoThrows extends RecursiveAstVisitor<void> {
  @override
  void visitThrowExpression(ThrowExpression node) =>
      unsupported(node.offset, 'Use an explicit throw statement in a handler.');
  @override
  void visitRethrowExpression(RethrowExpression node) => unsupported(
    node.offset,
    'Use an explicit rethrow statement in a handler.',
  );
}
