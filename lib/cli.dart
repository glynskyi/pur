/// Pur's command-line runner for projects with a trusted law prover.
library;

import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'pur.dart';
import 'src/check.dart' show declarationScope;
import 'src/imports.dart';
import 'src/regressions.dart';
import 'translation.dart';

const _usage = '''
Usage: dart run pur [options] [files or directories...]
Scans lib/ by default. Directories are searched recursively.
  --modular          Use verified summaries for scalar calls too
  --solver=NAME      builtin (default), z3, cvc5 or auto
  --timeout-ms=N     Deadline per external query (default 5000)
  --generate-regressions  Write replayable tests under test/pur_regressions/
  --json             Print a machine-readable report
  --list             Include the contracts found by the scan
  --write-lock       Save passing contracts to pur.lock
  --check-lock       Fail if contracts differ from pur.lock
  --require-contracts Fail if no contract clauses are found
  -h, --help         Print this help

Inspect a collection equation without checking contracts:
  dart run pur --translate=NAME file.dart
  Use a function name or Owner.method. Prints JSON.
''';

/// Runs the standard Pur CLI, optionally with a trusted domain prover.
/// A project runner can use this after verifying its domain theorems to
/// share the ordinary CLI diagnostics, source contract checks and lock.
Future<void> runPur(List<String> args, {LawProver? proveLaw}) async {
  if (args.contains('--help') || args.contains('-h')) {
    stdout.write(_usage);
    return;
  }
  if (args.any((option) => option.startsWith('--translate='))) {
    _translate(args);
    return;
  }
  final paths = <String>[];
  final write = args.contains('--write-lock');
  final check = args.contains('--check-lock');
  if (write && check) {
    stderr.writeln('Choose either --write-lock or --check-lock.');
    exitCode = 64;
    return;
  }
  PurSolver? solver;
  int? timeoutMs;
  for (final arg in args) {
    if (arg.startsWith('--solver=')) {
      final value = arg.substring('--solver='.length);
      if (solver != null || !PurSolver.values.any((s) => s.name == value)) {
        stderr.writeln('Choose one --solver=builtin|z3|cvc5|auto.');
        exitCode = 64;
        return;
      }
      solver = PurSolver.values.byName(value);
      continue;
    }
    if (arg.startsWith('--timeout-ms=')) {
      final value = int.tryParse(arg.substring('--timeout-ms='.length));
      if (timeoutMs != null || value == null || value < 1 || value > 3600000) {
        stderr.writeln('Choose one --timeout-ms value from 1 to 3600000.');
        exitCode = 64;
        return;
      }
      timeoutMs = value;
      continue;
    }
    if (const {
      '--json',
      '--require-contracts',
      '--modular',
      '--generate-regressions',
      '--list',
      '--write-lock',
      '--check-lock',
    }.contains(arg)) {
      continue;
    }
    if (arg.startsWith('-')) {
      stderr.writeln('Unknown option $arg\n$_usage');
      exitCode = 64;
      return;
    }
    paths.add(arg);
  }
  PurVerifier? verifier;
  final files = <String>{};
  var clauses = 0;
  try {
    for (final path in paths.isEmpty ? ['lib'] : paths) {
      if (File(path).existsSync() && path.endsWith('.dart')) {
        files.add(p.normalize(p.absolute(path)));
      } else if (Directory(path).existsSync()) {
        _collect(Directory(path), files);
      } else {
        throw FileSystemException('Expected a Dart file or directory', path);
      }
    }
    final issues = <ContractIssue>[];
    final contracts = <String>[];
    final sorts = <Map<String, Object>>[];
    final loops = <Map<String, Object>>[];
    final sequences = <Map<String, Object>>[];
    final failures = <Map<String, Object>>[];
    final successes = <Map<String, Object>>[];
    final calls = <Map<String, Object>>[];
    final lists = <Map<String, Object>>[];
    verifier = await PurVerifier.start(
      solver: solver ?? PurSolver.builtin,
      timeout: Duration(milliseconds: timeoutMs ?? 5000),
    );
    for (final path in files.toList()..sort()) {
      final source = File(path).readAsStringSync();
      final report = await verifier.check(
        source,
        path: p.relative(path),
        proveLaw: proveLaw,
        modular: args.contains('--modular'),
        imports: await _models(path, source),
      );
      clauses += report.clauses;
      final file = p.relative(path).split(p.separator).join('/');
      contracts.addAll(report.contracts.map((c) => '$file :: $c'));
      issues.addAll(report.issues);
      failures.addAll(
        report.failureProofs.map((s) => {'path': file, ...s.toJson()}),
      );
      successes.addAll(
        report.successProofs.map((s) => {'path': file, ...s.toJson()}),
      );
      sequences.addAll(
        report.sequenceProofs.map((s) => {'path': file, ...s.toJson()}),
      );
      calls.addAll(report.callProofs.map((s) => {'path': file, ...s.toJson()}));
      lists.addAll(report.listProofs.map((s) => {'path': file, ...s.toJson()}));
      loops.addAll(report.loopProofs.map((s) => {'path': file, ...s.toJson()}));
      sorts.addAll(report.sortProofs.map((s) => {'path': file, ...s.toJson()}));
    }
    contracts.sort();
    final empty =
        (write || check || args.contains('--require-contracts')) &&
        clauses == 0;
    if ((write || check) && issues.isEmpty && !(write && empty)) {
      issues.addAll(_lock(contracts, write: write));
    }
    if (empty || issues.isNotEmpty) exitCode = 1;
    final writer = args.contains('--generate-regressions')
        ? RegressionWriter(Directory.current)
        : null;
    if (writer != null) issues.forEach(writer.add);
    if (args.contains('--json')) {
      stdout.writeln(
        jsonEncode({
          'files': files.length,
          'clauses': clauses,
          'passed': exitCode == 0,
          'solver': verifier.solver.name,
          'queries': verifier.queries,
          if (args.contains('--list')) 'contracts': contracts,
          if (sorts.isNotEmpty) 'sortProofs': sorts,
          if (loops.isNotEmpty) 'loopProofs': loops,
          if (sequences.isNotEmpty) 'sequenceProofs': sequences,
          if (failures.isNotEmpty) 'failureProofs': failures,
          if (successes.isNotEmpty) 'successProofs': successes,
          if (calls.isNotEmpty) 'callProofs': calls,
          if (lists.isNotEmpty) 'listProofs': lists,
          if (writer != null) ...{
            'regressions': writer.paths.toList(),
            'skippedRegressions': writer.skipped,
          },
          'issues': issues,
        }),
      );
    } else {
      if (solver != null) {
        stdout.writeln(
          'Solver: ${verifier.solver.name}, ${verifier.queries} external queries.',
        );
      }
      if (args.contains('--list')) contracts.forEach(stdout.writeln);
      issues.forEach(stderr.writeln);
      if (writer != null) {
        for (final path in writer.paths) {
          stdout.writeln('Regression test: $path');
        }
        for (final why in writer.skipped) {
          stderr.writeln('Skipped regression: $why');
        }
      }
      if (empty) stderr.writeln('No contract clauses found.');
      stdout.writeln(
        '$clauses clauses in ${files.length} Dart files, ${issues.length} issues.',
      );
    }
  } on SmtException catch (error) {
    exitCode = 1;
    final issue = ContractIssue(
      path: 'solver',
      line: 1,
      column: 1,
      code: 'solver_error',
      message: error.message,
    );
    if (args.contains('--json')) {
      stdout.writeln(
        jsonEncode({
          'files': files.length,
          'clauses': clauses,
          'solver': (verifier?.solver ?? solver)?.name,
          'queries': verifier?.queries ?? 0,
          'passed': false,
          'issues': [issue],
        }),
      );
    } else {
      stderr.writeln(issue);
    }
  } on FileSystemException catch (error) {
    stderr.writeln(error);
    exitCode = 66;
  } finally {
    await verifier?.close();
  }
}

class _FindBody(final String name) extends RecursiveAstVisitor<void> {
  final matches = <FunctionBody>[];

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.parent is CompilationUnit && node.name.lexeme == name) {
      matches.add(node.functionExpression.body);
    }
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    if ('${declarationScope(node)}${node.name.lexeme}' == name) {
      matches.add(node.body);
    }
  }
}

void _translate(List<String> args) {
  const prefix = '--translate=';
  final options = args.where((a) => a.startsWith(prefix));
  final paths = args.where((a) => !a.startsWith('-'));
  if (args.length != 2 ||
      options.length != 1 ||
      paths.length != 1 ||
      options.single == prefix ||
      !paths.single.endsWith('.dart')) {
    stderr.writeln('Usage: dart run pur --translate=NAME file.dart');
    exitCode = 64;
    return;
  }
  final name = options.single.substring(prefix.length);
  final path = paths.single;
  try {
    final parsed = parseString(
      path: path,
      content: File(path).readAsStringSync(),
      throwIfDiagnostics: false,
    );
    try {
      if (parsed.errors.isNotEmpty) {
        final first = parsed.errors.first;
        throw UnsupportedTranslation(first.offset, first.message);
      }
      final finder = _FindBody(name);
      parsed.unit.accept(finder);
      final body = finder.matches.singleOrNull;
      if (body == null) {
        throw UnsupportedTranslation(
          0,
          'Expected exactly one declaration named $name.',
        );
      }
      final result = translateCollection(body);
      stdout.writeln(
        const JsonEncoder.withIndent('  ').convert({
          'mode': 'translation',
          'declaration': name,
          'line': parsed.lineInfo.getLocation(body.offset).lineNumber,
          'equation': result.toJson(),
        }),
      );
    } on UnsupportedTranslation catch (error) {
      final at = parsed.lineInfo.getLocation(error.offset);
      stderr.writeln(
        '$path:${at.lineNumber}:${at.columnNumber} [unsupported] ${error.reason}',
      );
      exitCode = 1;
    }
  } on FileSystemException catch (error) {
    stderr.writeln(error);
    exitCode = 66;
  }
}

const _header = '# Pur contracts v1';

List<ContractIssue> _lock(List<String> actual, {required bool write}) {
  final file = File('pur.lock');
  final type = FileSystemEntity.typeSync(file.path, followLinks: false);
  final exists = type == FileSystemEntityType.file;
  if (!exists && type != FileSystemEntityType.notFound) {
    throw FileSystemException('Expected a regular Pur lock file', file.path);
  }
  final previous = exists ? file.readAsLinesSync() : <String>[];
  if (exists && (previous.isEmpty || previous.first != _header)) {
    throw FileSystemException('Expected a regular Pur lock file', file.path);
  }
  if (write) {
    file.writeAsStringSync([_header, ...actual, ''].join('\n'));
    return [];
  }
  if (!exists) {
    throw FileSystemException('Run pur --write-lock first', file.path);
  }
  // Count duplicates as separate rules, but ignore their source order.
  final unmatched = <String, List<int>>{};
  for (var i = 1; i < previous.length; i++) {
    (unmatched[previous[i]] ??= []).add(i + 1);
  }
  final issues = <ContractIssue>[];
  for (final current in actual) {
    final lines = unmatched[current];
    if (lines == null || lines.isEmpty) {
      issues.add(
        ContractIssue(
          path: file.path,
          line: 1,
          column: 1,
          code: 'contract_added',
          message: 'New or changed rule: $current',
        ),
      );
    } else {
      lines.removeLast();
    }
  }
  for (final entry in unmatched.entries) {
    for (final line in entry.value) {
      issues.add(
        ContractIssue(
          path: file.path,
          line: line,
          column: 1,
          code: 'contract_removed',
          message: 'Missing or changed rule: ${entry.key}',
        ),
      );
    }
  }
  return issues;
}

void _collect(Directory directory, Set<String> paths) {
  for (final entry in directory.listSync(followLinks: false)) {
    if (entry is Directory) {
      final name = p.basename(entry.path);
      if (!name.startsWith('.') && name != 'build') _collect(entry, paths);
    } else if (entry is File && entry.path.endsWith('.dart')) {
      paths.add(p.normalize(entry.absolute.path));
    }
  }
}

Future<Map<String, String>> _models(String path, String source) async {
  if (!needsModels(source)) return const {};
  final file = File(path);
  for (var dir = file.parent; dir.path != dir.parent.path; dir = dir.parent) {
    final manifest = File(p.join(dir.path, 'pubspec.yaml'));
    if (!manifest.existsSync()) continue;
    final lib = p.join(dir.path, 'lib');
    if (!p.isWithin(lib, path)) break;
    final yaml = loadYaml(manifest.readAsStringSync());
    if (yaml is! YamlMap || yaml['name'] is! String) break;
    final relative = p.split(p.relative(path, from: dir.path)).join('/');
    return readModelImports(source, relative, yaml['name'] as String, (
      target,
    ) async {
      final model = File(p.joinAll([dir.path, ...target.split('/')]));
      if (!model.existsSync() ||
          !p.isWithin(
            Directory(lib).resolveSymbolicLinksSync(),
            model.resolveSymbolicLinksSync(),
          )) {
        return null;
      }
      return model.readAsString();
    });
  }
  return const {};
}
