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
  final Map<String, String>? reply,
]) implements Exception;

Never unsupported(int offset, String message) =>
    throw Problem(offset, 'unsupported', message);

final contractMarker = RegExp(
  r'//[/]?[ \t]*@(law|contract|requires?|ensures?|sequence|success|on|transformer|unique|increasing|invariants?|decreases?|awaits?|emits?)\b',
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

String declarationScope(AnnotatedNode node) {
  final owner = node.parent?.parent;
  final name = switch (owner) {
    ClassDeclaration() => owner.namePart.typeName.lexeme,
    EnumDeclaration() => owner.namePart.typeName.lexeme,
    ExtensionDeclaration() =>
      owner.name?.lexeme ??
          'extension on ${owner.onClause?.extendedType.toSource()}',
    MixinDeclaration() => owner.name.lexeme,
    ExtensionTypeDeclaration() => owner.namePart.typeName.lexeme,
    _ => null,
  };
  return name == null ? '' : '$name.';
}

Map<int, Clause> scanClauses(CompilationUnit unit) {
  final clauses = <int, Clause>{};
  // Use scanner tokens, never a source regex. Strings that quote a contract
  // (including test fixtures) are not contracts. Also find orphan comments.
  for (Token? token = unit.beginToken; token != null; token = token.next) {
    for (Token? c = token.precedingComments; c != null; c = c.next) {
      final clause = readClause(c);
      if (clause != null) clauses[c.offset] = clause;
    }
    if (token.isEof) break;
  }
  return clauses;
}

Iterable<Clause> headerClauses(
  AnnotatedNode node, [
  Map<int, Clause>? pending,
]) sync* {
  final tokens = node.documentationComment?.tokens ?? <Token>[];
  for (var i = 0; i < tokens.length; i++) {
    final current = pending == null
        ? readClause(tokens[i])
        : pending.remove(tokens[i].offset);
    if (current == null) continue;
    var clause = current;
    if (clause.kind == 'sequence' ||
        clause.kind == 'law' ||
        clause.kind == 'success' ||
        (clause.kind == 'ensures' &&
            (clause.text.contains('.where(') ||
                clause.text.contains('[') ||
                clause.text.contains('forall(') ||
                clause.text.endsWith('&&')))) {
      while (i + 1 < tokens.length) {
        final next = tokens[i + 1].lexeme;
        if (!next.startsWith('///')) break;
        final line = next.substring(3).trim();
        // A call or spread list can be wrapped at a delimiter. A
        // complete step only continues at the next arrow.
        if (line.isEmpty ||
            line.startsWith('@') ||
            (!(clause.kind == 'sequence' && line.startsWith('->')) &&
                !(clause.kind == 'success' &&
                    (line.startsWith('via ') || line.startsWith('when '))) &&
                !(clause.kind == 'law' && clause.text.endsWith('{')) &&
                !clause.text.endsWith('&&') &&
                !clause.text.endsWith('=>') &&
                !clause.text.endsWith('(') &&
                !clause.text.endsWith('[') &&
                !clause.text.endsWith(','))) {
          break;
        }
        clause = Clause(clause.offset, clause.kind, '${clause.text} $line');
        i++;
      }
    }
    // Dartdoc interprets bracketed comprehensions as documentation links.
    // Accept a single code span around a complete law, including wrapped
    // lines. Leave unmatched delimiters for the expression parser to reject.
    final text = clause.text;
    if (clause.kind == 'law' &&
        text.length >= 2 &&
        text.startsWith('`') &&
        text.endsWith('`')) {
      clause = Clause(
        clause.offset,
        clause.kind,
        text.substring(1, text.length - 1).trim(),
      );
    }
    yield clause;
  }
}
