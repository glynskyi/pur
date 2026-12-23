import 'package:analyzer/dart/ast/token.dart';

final class const Clause(
  final int offset,
  final String kind,
  final String text,
);

final class const Problem(
  final int offset,
  final String code,
  final String message,
) implements Exception;

Never unsupported(int offset, String message) =>
    throw Problem(offset, 'unsupported', message);

final contractMarker = RegExp(
  r'//[/]?[ \t]*@(contract|requires?|ensures?|sequence|on|transformer|unique|increasing|awaits?|emits?)\b',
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
