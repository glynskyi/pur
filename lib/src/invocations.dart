import 'package:analyzer/dart/ast/ast.dart';

const callPath = r'[a-zA-Z_$][\w$]*(?:\.[a-zA-Z_$][\w$]*)*';

String? invocationName(Expression? expression) => switch (expression) {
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
  DotShorthandInvocation(:final memberName) => '.${memberName.name}',
  DotShorthandConstructorInvocation(:final constructorName) =>
    '.${constructorName.name}',
  _ => null,
};

Expression? directReturn(FunctionBody body) => switch (body) {
  ExpressionFunctionBody(:final expression) => expression,
  BlockFunctionBody(
    block: Block(statements: [ReturnStatement(:final expression)]),
  ) =>
    expression,
  _ => null,
};
