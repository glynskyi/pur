import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'replay_types.dart';
import 'report.dart';

/// Emit only ordinary test calls, using typed witnesses and public identifiers.
/// No imported code, source expressions or documentation are executed here.
final class RegressionWriter(final Directory project) {
  final paths = <String>{};
  final skipped = <String>[];

  void add(ContractIssue issue) {
    final witness = issue.counterexample;
    if (witness == null) {
      if (const {
        'ensures_failed',
        'call_count_failed',
        'unproved_step',
      }.contains(issue.code)) {
        skipped.add(
          '${issue.path}:${issue.line} No replayable input for ${issue.code}.',
        );
      }
      return;
    }
    void skip(String reason) =>
        skipped.add('${issue.path}:${issue.line} $reason');
    final root = p.normalize(project.absolute.path);
    final file = File(p.normalize(p.join(root, issue.path)));
    final lib = p.join(root, 'lib');
    final manifest = File(p.join(root, 'pubspec.yaml'));
    if (!manifest.existsSync() ||
        !p.isWithin(lib, file.path) ||
        !file.existsSync() ||
        !p.isWithin(
          p.join(project.resolveSymbolicLinksSync(), 'lib'),
          file.resolveSymbolicLinksSync(),
        )) {
      return skip('Run from the package root on a public library in lib/.');
    }
    final relative = p.split(p.relative(file.path, from: lib)).join('/');
    final spec = loadYaml(manifest.readAsStringSync());
    if (spec is! YamlMap ||
        spec['name'] is! String ||
        !_identifier.hasMatch(spec['name'] as String) ||
        !RegExp(r'^[A-Za-z0-9_./-]+\.dart$').hasMatch(relative)) {
      return skip('Expected a package name and an importable library path.');
    }
    bool has(String name) => ['dev_dependencies', 'dependencies'].any((k) {
      final deps = spec[k];
      return deps is YamlMap && deps.containsKey(name);
    });
    final harness = has('test')
        ? 'test'
        : has('flutter_test')
        ? 'flutter_test'
        : null;
    if (harness == null) {
      return skip('Add test or flutter_test to dev_dependencies.');
    }
    final parsed = parseString(
      content: file.readAsStringSync(),
      throwIfDiagnostics: false,
    );
    final code = parsed.errors.isEmpty
        ? _render(
            parsed.unit,
            witness,
            'package:${spec['name']}/$relative',
            harness,
          )
        : null;
    if (code == null) {
      return skip('No supported public call for ${witness.declaration}.');
    }

    // Keep distinct counterexamples, preserve edited tests and reject links
    // even when a test directory already exists. Never truncate another file.
    var dir = root;
    for (final segment in ['test', 'pur_regressions']) {
      dir = p.join(dir, segment);
      if (_type(dir) == FileSystemEntityType.notFound) {
        Directory(dir).createSync();
      }
      if (_type(dir) != FileSystemEntityType.directory) {
        return skip('Unsafe test directory.');
      }
    }
    final stem = witness.declaration.replaceAll('.', '_').toLowerCase();
    final digest = code.codeUnits.fold<int>(
      0,
      (h, c) => (31 * h + c) & 0x7fffffff,
    );
    final name =
        '${stem.length > 80 ? stem.substring(0, 80) : stem}_${digest.toRadixString(16)}_test.dart';
    final output = File(p.join(dir, name));
    final type = _type(output.path);
    if (type == FileSystemEntityType.notFound) {
      output.createSync(exclusive: true);
      output.writeAsStringSync(code);
    } else if (type != FileSystemEntityType.file ||
        output.readAsStringSync() != code) {
      return skip('Preserved existing file $name.');
    }
    paths.add(p.relative(output.path, from: root));
  }

  FileSystemEntityType _type(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false);
}

final _identifier = RegExp(r'^[A-Za-z][A-Za-z0-9_]*$');

String? _render(
  CompilationUnit unit,
  Counterexample w,
  String uri,
  String harness,
) {
  final parts = w.declaration.split('.');
  if (!parts.every(_identifier.hasMatch) ||
      unit.directives.any((d) => d is PartOfDirective)) {
    return null;
  }
  final replay = ReplayTypes();
  final names = replay.names;
  // Instantiate a small, checked subset of generic APIs with int.
  String? generics(TypeParameterList? types) {
    if (types == null) return '';
    if (!replay.bind(types)) return null;
    return '<${List.filled(types.typeParameters.length, 'int').join(', ')}>';
  }

  final sequence = replay.sequence;
  String prefix = 'subject';
  late final FormalParameterList? params;
  late final FunctionBody body;
  late final TypeParameterList? types;
  late final String? result;
  if (parts.length == 1) {
    final f = unit.declarations
        .whereType<FunctionDeclaration>()
        .where((d) => d.name.lexeme == parts.single)
        .singleOrNull;
    if (f == null || f.isGetter || f.isSetter || w.inputs.containsKey('this')) {
      return null;
    }
    params = f.functionExpression.parameters;
    body = f.functionExpression.body;
    types = f.functionExpression.typeParameters;
    result = f.returnType?.toSource();
  } else if (parts.length == 2) {
    final ext = unit.declarations
        .whereType<ExtensionDeclaration>()
        .where((e) => e.name?.lexeme == parts.first)
        .singleOrNull;
    final receiver = w.inputs['this'];
    if (ext == null || receiver is! List<int>) return null;
    final args = generics(ext.typeParameters);
    if (args == null || !sequence(ext.onClause?.extendedType.toSource())) {
      return null;
    }
    final method = ext.body.members
        .whereType<MethodDeclaration>()
        .where((m) => m.name.lexeme == parts.last)
        .singleOrNull;
    if (method == null ||
        method.isStatic ||
        method.isGetter ||
        method.isSetter) {
      return null;
    }
    params = method.parameters;
    body = method.body;
    types = method.typeParameters;
    result = method.returnType?.toSource();
    prefix = 'subject.${parts.first}$args(<int>$receiver)';
  } else {
    return null;
  }
  final typeArgs = generics(types);
  if (params == null ||
      typeArgs == null ||
      body.isGenerator ||
      result == null) {
    return null;
  }
  if (body.isAsynchronous && !result.startsWith('Future<')) return null;
  final async = result.startsWith('Future<');
  final arguments = <String>[];
  var counts = false;
  for (final p in params.parameters) {
    final id = p.name?.lexeme;
    if (id == null ||
        p.isNamed && !_identifier.hasMatch(id) ||
        p.functionTypedSuffix != null) {
      return null;
    }
    final value = w.inputs[id], type = p.type;
    String? literal;
    if (id == w.callback &&
        type is GenericFunctionType &&
        type.typeParameters == null &&
        type.question == null) {
      final formals = type.parameters.parameters;
      if (formals.length > 1 ||
          formals.any(
            (f) =>
                !f.isRequiredPositional ||
                f.functionTypedSuffix != null ||
                !names.contains(f.type?.toSource()),
          )) {
        return null;
      }
      final output = type.returnType?.toSource();
      final arg = formals.isEmpty ? '' : 'int value';
      final returns = switch (output) {
        'void' => '',
        'bool' => '\n      return true;',
        final String s
            when names.contains(s.replaceFirst(RegExp(r'\?$'), '')) =>
          formals.isEmpty ? '\n      return 0;' : '\n      return value;',
        _ => null,
      };
      if (returns == null) return null;
      literal = '($arg) {\n      calls++;$returns\n    }';
      counts = true;
    } else if (value is List<int> && sequence(type?.toSource())) {
      literal = '<int>$value';
    } else if (value is int && type?.toSource() == 'int' ||
        value is bool && type?.toSource() == 'bool') {
      literal = value.toString();
    }
    if (literal == null) return null;
    arguments.add(p.isNamed ? '$id: $literal' : literal);
  }
  if (counts != (w.callback != null) || !counts && result != 'int') return null;
  final expected = w.expected;
  final matcher = switch (w.relation) {
    '==' => '$expected',
    '!=' => 'isNot($expected)',
    '>=' => 'greaterThanOrEqualTo($expected)',
    '<=' => 'lessThanOrEqualTo($expected)',
    '>' => 'greaterThan($expected)',
    '<' => 'lessThan($expected)',
    _ => null,
  };
  if (matcher == null) return null;
  final call = '$prefix.${parts.last}$typeArgs(${arguments.join(', ')})';
  final binding = result == 'void' || result == 'Future<void>'
      ? ''
      : 'final _ = ';
  final buffer = StringBuffer()
    ..writeln(
      '// Generated by Pur. Keep this example when changing the implementation.',
    )
    ..writeln("import '$uri' as subject;")
    ..writeln("import 'package:$harness/$harness.dart';")
    ..writeln()
    ..writeln('void main() {')
    ..writeln(
      "  test('${w.declaration} ${counts ? 'call count' : 'result'}', ()${async ? ' async' : ''} {",
    );
  if (counts) {
    buffer
      ..writeln('    var calls = 0;')
      ..writeln('    $binding${async ? 'await ' : ''}$call;')
      ..writeln('    expect(calls, $matcher);');
  } else {
    buffer.writeln('    expect($call, $matcher);');
  }
  buffer
    ..writeln('  });')
    ..writeln('}');
  final source = buffer.toString();
  return parseString(content: source, throwIfDiagnostics: false).errors.isEmpty
      ? source
      : null;
}
