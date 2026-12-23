import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'case_rule.dart';
import 'clause.dart';
import 'decisions.dart';
import 'imports.dart';
import 'integer.dart';
import 'invocations.dart';

part 'list_buckets.dart';
part 'list_loop.dart';
part 'list_models.dart';
part 'list_partition.dart';
part 'list_sum.dart';

bool returnsList(AnnotatedNode node) {
  final type = switch (node) {
    MethodDeclaration(:final returnType) ||
    FunctionDeclaration(:final returnType) => returnType,
    _ => null,
  };
  return type is NamedType &&
      type.name.lexeme == 'List' &&
      type.importPrefix == null &&
      type.question == null;
}

Expression? _directResult(FunctionBody body) => switch (body) {
  ExpressionFunctionBody(:final expression) => expression,
  BlockFunctionBody(
    block: Block(statements: [ReturnStatement(:final expression)]),
  ) =>
    expression,
  _ => null,
};

/// A mapper returning a switch directly still uses ordinary case clauses,
/// even if its declared return type happens to be a list.
bool isListMap(FunctionBody body) {
  final result = _directResult(body);
  return _call(result, 'mapNotNull') != null ||
      _call(_call(result, 'toList')?.target, 'map') != null;
}

int? _literal(Expression? e) {
  if (e is! IntegerLiteral ||
      e.value == null ||
      !RegExp(r'^[0-9][0-9_]*$').hasMatch(e.literal.lexeme)) {
    return null;
  }
  final value = e.value!;
  return value >= 0 ? value : null;
}

bool _named(Expression? e, String name) =>
    e is SimpleIdentifier && e.name == name;

/// Establish shape separately from the contents of the returned list.
final class ListProof(
  final AnnotatedNode node,
  final String name,
  final FormalParameterList? parameters,
  final FunctionBody body,
  final Map<String, String> imports,
  final Decisions decisions,
) {
  late final _loop = _Loop.read(body);
  late final _models = _Models(node, imports);
  Clause? _domain;
  _Partition? _groups;
  bool _usedDomain = false;

  void check(List<Clause> clauses) {
    if (body.isAsynchronous || body.isGenerator) {
      unsupported(body.offset, '$name: return a List synchronously.');
    }
    for (final pre in clauses.where((c) => c.kind == 'requires')) {
      if (_domain != null) {
        unsupported(pre.offset, 'Use one every clause for the group key.');
      }
      _domain = pre;
    }
    final labels = <Clause>[];
    for (final clause in clauses.where((c) => c.kind != 'requires')) {
      if (clause.kind != 'ensures') {
        unsupported(clause.offset, '$name: expected a List postcondition.');
      }
      if (clause.text.startsWith('case ')) {
        labels.add(clause);
        continue;
      }
      final condition = parseContractExpression(clause.text);
      if (condition is! BinaryExpression || condition.operator.lexeme != '==') {
        throw Problem(
          clause.offset,
          'invalid_contract',
          '$name: expected a List equality.',
        );
      }
      final left = condition.leftOperand, right = condition.rightOperand;
      final expected = _literal(right);
      if (left.toSource() == 'result.length' && expected != null) {
        final count = _length();
        if (count != expected) {
          throw Problem(
            clause.offset,
            'ensures_failed',
            '$name: expected $expected items, found $count.',
          );
        }
      } else if (left.toSource() == 'result.length' &&
          right is PrefixedIdentifier &&
          right.identifier.name == 'length') {
        final input = right.prefix.name;
        _inputType(input, clause.offset);
        final result = _directResult(body);
        final map = _call(_call(result, 'toList')?.target, 'map');
        if (input == 'result' ||
            result == null ||
            map == null ||
            !_named(map.target, input)) {
          unsupported(
            body.offset,
            'Expected a direct map of $input followed by toList.',
          );
        }
        result.accept(_OnlyUses({input: map.target!}));
      } else if (left is PropertyAccess && left.target is IndexExpression) {
        _checkIndex(left, right, clause.offset);
      } else if (left is MethodInvocation && left.methodName.name == 'sum') {
        _checkSum(clause, left, right);
      } else {
        unsupported(clause.offset, '$name: unsupported List postcondition.');
      }
    }
    // Validate the partition before its labels, regardless of comment order.
    for (final clause in labels) {
      _label(clause);
    }
    if (_domain != null && !_usedDomain) {
      unsupported(
        _domain!.offset,
        'A list precondition needs a matching bucket total.',
      );
    }
  }

  int _length() {
    final result = _directResult(body);
    if (result == null) return _loop.length;
    if (result is ListLiteral &&
        result.elements.every((item) => item is Expression)) {
      return result.elements.length;
    }
    if (invocationName(result) == 'List.generate') {
      final args = switch (result) {
        MethodInvocation(:final argumentList) ||
        InstanceCreationExpression(
          :final argumentList,
        ) => argumentList.arguments,
        _ => null,
      };
      if (args != null &&
          args.length >= 2 &&
          _literal(args.first.argumentExpression) != null) {
        return _literal(args.first.argumentExpression)!;
      }
    }
    unsupported(
      result.offset,
      '$name: use a plain list, List.generate or a counted loop.',
    );
  }
}
