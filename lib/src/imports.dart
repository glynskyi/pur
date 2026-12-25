import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import 'clause.dart';

bool needsModels(String source) =>
    contractMarker.hasMatch(source) &&
    (RegExp(
          r'\b(?:invariant|decreases)\b|\b(?:old|permutation|originalIndex)\s*\(',
        ).hasMatch(source) ||
        RegExp(r'\bensures\s+calls\s*\(').hasMatch(source) ||
        (RegExp(r'\bensures\s+sorted\s*\(').hasMatch(source) &&
            RegExp(r'\bby\s*:').hasMatch(source)) ||
        RegExp(r'\.\s*sum\s*\(|\bresult\s*(?:\[|==\s*[\w$]+\s*\.\s*where\b)')
            .hasMatch(source) ||
        (RegExp(r'\bensures\s+case\s').hasMatch(source) &&
            RegExp(r'\bList\s*<').hasMatch(source)));

Iterable<ImportDirective> directImports(CompilationUnit unit) =>
    unit.directives.whereType<ImportDirective>().where(
      (d) =>
          d.asKeyword == null &&
          d.configurations.isEmpty &&
          d.combinators.isEmpty,
    );

bool importsJiffy(AnnotatedNode node) {
  final unit = node.root as CompilationUnit;
  return directImports(unit)
          .any((i) => i.uri.stringValue == 'package:jiffy/jiffy.dart') &&
      !unit.declarations.whereType<ClassDeclaration>().any(
        (d) => d.namePart.typeName.lexeme == 'Jiffy',
      );
}

/// Share resolution rules between the CLI and builder. Only read direct,
/// unprefixed imports in this package's lib directory.
Future<Map<String, String>> readModelImports(
  String source,
  String path,
  String package,
  Future<String?> Function(String path) read,
) async {
  final models = <String, String>{};
  if (!needsModels(source)) return models;
  final unit = parseString(content: source, throwIfDiagnostics: false).unit;
  for (final d in directImports(unit)) {
    final uri = d.uri.stringValue;
    if (uri == null || !uri.endsWith('.dart')) continue;
    final prefix = 'package:$package/';
    final local = uri.startsWith(prefix)
        ? 'lib/${uri.substring(prefix.length)}'
        : p.posix.join(p.posix.dirname(path), uri);
    if (!RegExp(r'^[a-zA-Z0-9_./-]+$').hasMatch(local)) continue;
    final target = p.posix.normalize(local);
    if (!target.startsWith('lib/') || target == path) continue;
    final text = await read(target);
    if (text != null) models[uri] = text;
  }
  return models;
}
