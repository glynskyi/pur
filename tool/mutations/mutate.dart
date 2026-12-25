// Small textual edits that usually break an algorithm. Pairs of edits also
// reach variants where one mistake hides another.
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';

typedef Edit = ({int start, int end, String text});

const _swaps = [
  ['<', '<=', '>', '>='],
  ['==', '!='],
  ['+', '-'],
  ['++', '--'],
  ['+=', '-='],
  ['&&', '||'],
  [r'$1', r'$2'],
  ['true', 'false'],
];
final _digits = RegExp(r'^\d+$');
final _name = RegExp(r'^[a-z]\w*$');

/// Single edits to function bodies and to the invariants inside them.
/// [names] lists locals that may replace one another.
List<Edit> edits(String source, Set<String> names) {
  final unit = parseString(content: source).unit;
  final out = <Edit>[];
  void token(Token t, int base, {required bool declares}) {
    final s = t.lexeme;
    void put(String text) =>
        out.add((start: base + t.offset, end: base + t.end, text: text));
    for (final group in _swaps) {
      if (group.contains(s)) group.where((x) => x != s).forEach(put);
    }
    if (_digits.hasMatch(s)) {
      final n = int.parse(s);
      put('${n + 1}');
      if (n > 0) put('${n - 1}');
    }
    if (names.contains(s) && _name.hasMatch(s) && !declares) {
      names.where((x) => x != s).forEach(put);
    }
  }

  void visit(FunctionBody body) {
    for (
      Token? t = body.beginToken;
      t != null && t.offset < body.end;
      t = t.next
    ) {
      final before = t.previous?.lexeme;
      token(
        t,
        0,
        declares: const {'var', 'final', 'int', 'bool', '.'}.contains(before),
      );
      for (Token? c = t.precedingComments; c != null; c = c.next) {
        final at = c.lexeme.indexOf('@invariant');
        if (at < 0) continue;
        // Scan the clause as an expression of its own.
        final start = at + '@invariant'.length;
        const prefix = 'final x = ';
        final clause = parseString(
          content: '$prefix${c.lexeme.substring(start)};',
          throwIfDiagnostics: false,
        ).unit;
        final shift = c.offset + start - prefix.length;
        for (Token? k = clause.beginToken; k != null && !k.isEof; k = k.next) {
          if (k.offset < prefix.length || k.lexeme == ';') continue;
          token(k, shift, declares: k.previous?.lexeme == '.');
        }
        out.add((start: c.offset, end: c.end, text: ''));
      }
    }
    body.accept(_Statements(source, out));
  }

  for (final d in unit.declarations) {
    if (d is FunctionDeclaration) visit(d.functionExpression.body);
  }
  return out;
}

final class _Statements(final String source, final List<Edit> out)
    extends RecursiveAstVisitor<void> {
  @override
  void visitBlock(Block node) {
    final all = node.statements;
    for (final s in all) {
      out.add((start: s.offset, end: s.end, text: ''));
    }
    for (var i = 1; i < all.length; i++) {
      final a = all[i - 1], b = all[i];
      out.add((
        start: a.offset,
        end: b.end,
        text:
            '${source.substring(b.offset, b.end)} '
            '${source.substring(a.offset, a.end)}',
      ));
    }
    super.visitBlock(node);
  }
}

String apply(String source, List<Edit> list) {
  final order = [...list]..sort((a, b) => b.start.compareTo(a.start));
  for (final e in order) {
    source = source.replaceRange(e.start, e.end, e.text);
  }
  return source;
}

/// The original, each single edit and every [stride]-th independent pair.
Set<String> variants(String source, Set<String> names, {int stride = 1}) {
  final all = edits(source, names);
  final out = {source};
  var pair = 0;
  for (var i = 0; i < all.length; i++) {
    out.add(apply(source, [all[i]]));
    for (var j = i + 1; j < all.length; j++) {
      if (all[i].start < all[j].end && all[j].start < all[i].end) continue;
      if (pair++ % stride == 0) out.add(apply(source, [all[i], all[j]]));
    }
  }
  return out;
}
