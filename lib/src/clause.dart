import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

import 'report.dart';

final class const Clause(
  final int offset,
  final String kind,
  final String text,
);

final class const Problem(
  final int offset,
  final String code,
  final String message, [
  final Counterexample? counterexample,
]) implements Exception;

Never unsupported(int offset, String message) =>
    throw Problem(offset, 'unsupported', message);

final contractMarker = RegExp(
  r'//[/]?[ \t]*@(contract|requires?|ensures?|sequence|on|transformer|unique|increasing|invariants?|decreases?|awaits?|emits?)\b',
);
final _old = RegExp(r'^(\S+)\s*(.*)$');

Clause? readClause(Token token) {
  final match = contractMarker.matchAsPrefix(token.lexeme);
  if (match == null) return null;
  final kind = match[1]!;
  final tail = token.lexeme.substring(match.end).trim();
  if (kind != 'contract') return Clause(token.offset, kind, tail);
  final legacy = _old.firstMatch(tail);
  return Clause(token.offset, legacy?[1] ?? '', legacy?[2] ?? '');
}

/// Parse exactly one expression with no trailing statements or comments.
Expression? parseContractExpression(String source) {
  const prefix = 'Object f() => ';
  final parsed = parseString(
    content: '$prefix$source;',
    throwIfDiagnostics: false,
  );
  if (parsed.unit.declarations case [
    FunctionDeclaration(
      functionExpression: FunctionExpression(
        body: ExpressionFunctionBody(:final expression),
      ),
    ),
  ]) {
    if (parsed.errors.isEmpty &&
        expression.offset == prefix.length &&
        expression.end == prefix.length + source.length) {
      return expression;
    }
  }
  return null;
}
