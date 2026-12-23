import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'clause.dart';
import 'invocations.dart';

part 'latest.dart';
part 'request_number.dart';

final _policy = RegExp(
  r'^([a-zA-Z_$][\w$]*)\s+(sequential|restartable|droppable|concurrent)$',
);

/// A structural check on the registration. A transformer governs a single
/// event bucket. It cannot serialize two independently registered handlers.
void checkTransformer(ClassDeclaration node, Clause clause) {
  final match = _policy.firstMatch(clause.text);
  if (match == null) {
    throw Problem(
      clause.offset,
      'invalid_contract',
      'Use @transformer EventName sequential, restartable, droppable or concurrent.',
    );
  }
  final event = match[1]!, policy = match[2]!;
  final name = node.namePart.typeName.lexeme;
  final call = _registration(node, clause, event);
  final value = _transformer(call);
  if (value is MethodInvocation &&
      value.methodName.name == policy &&
      value.argumentList.arguments.isEmpty &&
      !value.isNullAware &&
      !value.isCascaded) {
    if (_importsPolicy(node, value)) return;
    unsupported(
      value.offset,
      '$name: import $policy directly from package:bloc_concurrency/bloc_concurrency.dart.',
    );
  }
  throw Problem(
    value?.offset ?? call.offset,
    'transformer_failed',
    '$name: on<$event> needs transformer: $policy(), found ${value?.toSource() ?? "no transformer"}.',
  );
}

MethodInvocation _registration(
  ClassDeclaration node,
  Clause clause,
  String event,
) {
  final name = node.namePart.typeName.lexeme;
  if (node.extendsClause?.superclass.name.lexeme != 'Bloc') {
    unsupported(clause.offset, '$name: expected a direct subclass of Bloc.');
  }
  final bodies = <FunctionBody>[];
  for (final member in node.body.members) {
    switch (member) {
      case ConstructorDeclaration(:final body):
        bodies.add(body);
      case PrimaryConstructorBody(:final body):
        bodies.add(body);
      default:
        break;
    }
  }
  if (bodies.length != 1 || bodies.single is! BlockFunctionBody) {
    unsupported(clause.offset, '$name: use one constructor with a block body.');
  }
  final block = (bodies.single as BlockFunctionBody).block;
  final registrations = _Registrations(event);
  node.visitChildren(registrations);
  if (registrations.calls.length != 1) {
    throw Problem(
      clause.offset,
      'transformer_failed',
      '$name: expected exactly one on<$event> registration, found ${registrations.calls.length}.',
    );
  }
  final call = registrations.calls.single;
  if (call.parent is! ExpressionStatement ||
      call.parent?.parent != block ||
      call.isCascaded ||
      call.isNullAware ||
      block.statements
          .takeWhile((s) => s != call.parent)
          .any(
            (s) =>
                s is! ExpressionStatement && s is! VariableDeclarationStatement,
          )) {
    unsupported(
      call.offset,
      '$name: register on<$event> directly in the constructor.',
    );
  }
  return call;
}

Expression? _transformer(MethodInvocation call) {
  final args = call.argumentList.arguments.whereType<NamedArgument>().where(
    (a) => a.name.lexeme == 'transformer',
  );
  return args.length == 1 ? args.single.argumentExpression : null;
}

bool _importsPolicy(ClassDeclaration node, MethodInvocation value) {
  final prefix = value.target?.toSource();
  return (node.root as CompilationUnit).directives
      .whereType<ImportDirective>()
      .any(
        (i) =>
            i.uri.stringValue ==
                'package:bloc_concurrency/bloc_concurrency.dart' &&
            i.prefix?.name == prefix &&
            i.configurations.isEmpty &&
            i.combinators.every(
              (c) => switch (c) {
                ShowCombinator() => c.shownNames.any(
                  (n) => n.name == value.methodName.name,
                ),
                HideCombinator() => c.hiddenNames.every(
                  (n) => n.name != value.methodName.name,
                ),
              },
            ),
      );
}

final class _Registrations(final String event)
    extends RecursiveAstVisitor<void> {
  final calls = <MethodInvocation>[];
  @override
  void visitMethodInvocation(MethodInvocation node) {
    if (node.methodName.name == 'on' &&
        (node.realTarget == null || node.realTarget is ThisExpression) &&
        node.typeArguments?.toSource() == '<$event>') {
      calls.add(node);
    }
    super.visitMethodInvocation(node);
  }
}
