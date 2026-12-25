import 'dart:collection';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;

import 'clause.dart';

bool needsModels(String source) =>
    contractMarker.hasMatch(source) &&
    RegExp(r'\b(ensures|sequence|success|invariant|decreases)\b')
        .hasMatch(source);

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

// An abstract method can select one concrete sequence proof. This is a
// dispatch assumption, never a request to instantiate or execute a class.
final _binding = RegExp(
  r"^from ([A-Za-z_]\w*) in '([A-Za-z0-9_./:-]+\.dart)'$",
);
(String, String)? sequenceBinding(Clause clause) {
  if (clause.kind != 'sequence') return null;
  final match = _binding.firstMatch(clause.text);
  return match == null ? null : (match[1]!, match[2]!);
}

String? _resolve(String base, String ref) {
  if (!ref.endsWith('.dart') ||
      !RegExp(r'^(?:package:[a-zA-Z0-9_]+/)?[a-zA-Z0-9_./-]+$').hasMatch(ref) ||
      ref.startsWith('/')) {
    return null;
  }
  final absolute = ref.startsWith('package:');
  final key = p.posix.normalize(
    absolute ? ref : p.posix.join(p.posix.dirname(base), ref),
  );
  if (base.startsWith('package:') &&
      !key.startsWith('${base.split('/').first}/')) {
    return null;
  }
  if (absolute && key != ref) return null;
  return key;
}

Iterable<ImportDirective> _directives(CompilationUnit unit) => unit.directives
    .whereType<ImportDirective>()
    .where((d) => d.configurations.isEmpty && d.deferredKeyword == null);

// Keep the legacy map of direct import spellings separate from the graph.
// E.g. a model matcher must never pick a class from a sibling's imports.
final class _Files extends UnmodifiableMapView<String, String> {
  _Files(this.entry, this.sources, Map<String, String> direct) : super(direct);
  final String entry;
  final Map<String, String> sources;
}

/// Read through the supplied callback so build_runner records every input.
/// Canonical package URIs collapse cycles and relative/package aliases.
Future<Map<String, String>> readModelImports(
  String source,
  String path,
  String package,
  Future<String?> Function(String path) read,
) async {
  if (!needsModels(source) || !path.startsWith('lib/')) return const {};
  final prefix = 'package:$package/';
  final entry = '$prefix${path.substring(4)}';
  final direct = <String, String>{};
  final sources = {entry: source};
  final pending = [entry];
  final seen = {entry};
  while (pending.isNotEmpty) {
    final current = pending.removeLast();
    final unit = parseString(
      content: sources[current]!,
      throwIfDiagnostics: false,
    ).unit;
    final refs = <String>{
      for (final d in _directives(unit)) ?d.uri.stringValue,
      for (final c in scanClauses(unit).values) ?sequenceBinding(c)?.$2,
    };
    for (final ref in refs) {
      final key = _resolve(current, ref);
      if (key == null || !key.startsWith(prefix)) continue;
      if (seen.add(key)) {
        final text = await read('lib/${key.substring(prefix.length)}');
        if (text == null) continue;
        sources[key] = text;
        if (needsModels(text)) pending.add(key);
      }
      if (current == entry && sources.containsKey(key)) {
        direct[ref] = sources[key]!;
      }
    }
  }
  return _Files(entry, sources, direct);
}

/// Per-check source graph. The public in-memory API also accepts a map of
/// URIs relative to the entry file or absolute package: URIs.
final class ProofSources {
  ProofSources(
    ParseStringResult parsed,
    String path,
    String source,
    Map<String, String> imports,
  ) {
    final uri = imports is _Files ? imports.entry : path;
    entry = parsed.unit;
    if (imports is _Files) {
      _sources.addAll(imports.sources);
    } else {
      for (final pair in imports.entries) {
        final key = _resolve(uri, pair.key);
        if (key != null) _sources[key] = pair.value;
      }
    }
    _sources[uri] = source;
    _parsed[uri] = parsed;
    _uris[entry] = uri;
  }

  late final CompilationUnit entry;
  final _sources = <String, String>{};
  final _parsed = <String, ParseStringResult>{};
  final _uris = <CompilationUnit, String>{};

  String uri(AstNode node) => _uris[node.root]!;
  ParseStringResult file(AstNode node) => _parsed[uri(node)]!;
  String location(AstNode node, int at) =>
      '${uri(node)}:${file(node).lineInfo.getLocation(at).lineNumber}';

  Map<String, String> models(AstNode node) {
    final models = <String, String>{};
    for (final d in directImports(node.root as CompilationUnit)) {
      final ref = d.uri.stringValue;
      if (ref == null) continue;
      final text = _sources[_resolve(uri(node), ref)];
      if (text != null) models[ref] = text;
    }
    return models;
  }

  CompilationUnit? load(AstNode from, String ref) {
    final key = _resolve(uri(from), ref);
    final text = _sources[key];
    if (text == null || key == null) return null;
    final result = _parsed.putIfAbsent(
      key,
      () => parseString(content: text, path: key, throwIfDiagnostics: false),
    );
    if (result.errors.isNotEmpty) return null;
    _uris[result.unit] = key;
    return result.unit;
  }

  // A static member of an imported class or a top-level function.
  // Never infer an instance method by searching classes for its spelling.
  AnnotatedNode? callable(AnnotatedNode from, MethodInvocation call) {
    if (call.isCascaded || call.isNullAware || call.typeArguments != null) {
      return null;
    }
    final id = call.methodName.name;
    final receiver = call.realTarget;
    final owner = from.parent?.parent;
    final first = switch (receiver) {
      SimpleIdentifier() => receiver.name,
      PrefixedIdentifier() => receiver.prefix.name,
      _ => id,
    };
    // A field holding an object or tear-off can hide an import or a
    // top-level function, even in otherwise perfectly well-typed code.
    if (owner is ClassDeclaration) {
      if (owner.body.members.whereType<FieldDeclaration>().any(
        (field) => field.fields.variables.any((v) => v.name.lexeme == first),
      )) {
        return null;
      }
      if (owner.namePart
          case PrimaryConstructorDeclaration(:final formalParameters)
          when formalParameters.parameters.any(
            (p) => p.name?.lexeme == first,
          )) {
        return null;
      }
    }
    if (receiver == null) {
      if (from is MethodDeclaration && owner is ClassDeclaration) {
        final methods = owner.body.members.whereType<MethodDeclaration>().where(
          (d) => d.name.lexeme == id,
        );
        if (methods.isNotEmpty) {
          final method = methods.singleOrNull;
          return from.isStatic && method != null && method.isStatic
              ? method
              : null;
        }
      }
      final top = lookup(from, id);
      return top is FunctionDeclaration ? top : null;
    }
    if (receiver is SimpleIdentifier) {
      final top = lookup(from, id, prefix: receiver.name);
      if (top is FunctionDeclaration) return top;
    }
    final cls = switch (receiver) {
      SimpleIdentifier() => lookup(from, receiver.name),
      PrefixedIdentifier() => lookup(
        from,
        receiver.identifier.name,
        prefix: receiver.prefix.name,
      ),
      _ => null,
    };
    if (cls is! ClassDeclaration ||
        (cls.root != from.root && id.startsWith('_'))) {
      return null;
    }
    return cls.body.members
        .whereType<MethodDeclaration>()
        .where((m) => m.name.lexeme == id && m.isStatic)
        .singleOrNull;
  }

  // Resolve only actual imports of the declaring file. A local declaration
  // hides an imported one. Never choose by global name or filename.
  CompilationUnitMember? lookup(AstNode from, String id, {String? prefix}) {
    Iterable<CompilationUnitMember> find(CompilationUnit unit) =>
        unit.declarations.where(
          (d) => switch (d) {
            ClassDeclaration() => d.namePart.typeName.lexeme == id,
            ExtensionDeclaration() => d.name?.lexeme == id,
            FunctionDeclaration() => d.name.lexeme == id,
            TopLevelVariableDeclaration() => d.variables.variables.any(
              (v) => v.name.lexeme == id,
            ),
            _ => false,
          },
        );
    final here = from.root as CompilationUnit;
    if (prefix != null && find(here).isNotEmpty) {
      return null;
    }
    if (prefix == null) {
      final local = find(here);
      if (local.isNotEmpty) return local.singleOrNull;
    }
    if (id.startsWith('_')) return null;
    final matches = <CompilationUnitMember>{};
    for (final d in _directives(here)) {
      if (d.prefix?.name != prefix ||
          !d.combinators.every(
            (c) => switch (c) {
              ShowCombinator() => c.shownNames.any((n) => n.name == id),
              HideCombinator() => c.hiddenNames.every((n) => n.name != id),
            },
          )) {
        continue;
      }
      final ref = d.uri.stringValue;
      if (ref == null) continue;
      final key = _resolve(uri(from), ref);
      final text = _sources[key];
      if (text == null || !text.contains(id)) continue;
      final unit = load(from, ref);
      if (unit == null) return null;
      matches.addAll(find(unit));
    }
    return matches.singleOrNull;
  }
}
