/// The build_runner entry point. No runtime code is generated.
library;

import 'dart:convert';

import 'package:build/build.dart';

import 'pur.dart';
import 'src/clause.dart';
import 'src/imports.dart';

/// Builds cache-only reports and fails builds with contract issues.
Builder contractBuilder(BuilderOptions options) {
  final name = options.config['solver'] ?? 'builtin';
  final modular = options.config['modular'] ?? false;
  if (modular is! bool) throw ArgumentError('Pur modular must be a Boolean.');
  final ms = options.config['timeout_ms'] ?? 5000;
  if (name is! String || !PurSolver.values.any((s) => s.name == name)) {
    throw ArgumentError('Pur solver must be builtin, z3, cvc5 or auto.');
  }
  if (ms is! int || ms < 1 || ms > 3600000) {
    throw ArgumentError('Pur timeout_ms must be an integer from 1 to 3600000.');
  }
  return _ContractBuilder(
    PurSolver.values.byName(name),
    Duration(milliseconds: ms),
    modular,
  );
}

final class _ContractBuilder(
  final PurSolver solver,
  final Duration timeout,
  final bool modular,
) implements Builder {
  @override
  Map<String, List<String>> get buildExtensions => const {
    '.dart': ['.pur.json'],
  };

  @override
  Future<void> build(BuildStep buildStep) async {
    final input = buildStep.inputId;
    final source = await buildStep.readAsString(input);
    if (!contractMarker.hasMatch(source)) return;
    // Builders may verify several inputs in parallel. Each marked file
    // owns one session so solver scopes cannot overlap or outlive a build.
    final session = await PurVerifier.start(solver: solver, timeout: timeout);
    late final ContractReport report;
    try {
      final imports = await readModelImports(
        source,
        input.path,
        input.package,
        (path) async {
          final id = AssetId(input.package, path);
          return await buildStep.canRead(id)
              ? await buildStep.readAsString(id)
              : null;
        },
      );
      report = await session.check(
        source,
        path: input.path,
        imports: imports,
        modular: modular,
      );
    } finally {
      await session.close();
    }
    if (report.clauses == 0) return;
    for (final issue in report.issues) {
      log.severe(issue.toString());
    }
    if (report.passed) {
      await buildStep.writeAsString(
        input.changeExtension('.pur.json'),
        jsonEncode({
          'path': input.path,
          'clauses': report.clauses,
          'solver': session.solver.name,
          'queries': session.queries,
          if (report.sortProofs.isNotEmpty) 'sortProofs': report.sortProofs,
          if (report.loopProofs.isNotEmpty) 'loopProofs': report.loopProofs,
          if (report.failureProofs.isNotEmpty)
            'failureProofs': report.failureProofs,
          if (report.successProofs.isNotEmpty)
            'successProofs': report.successProofs,
          if (report.sequenceProofs.isNotEmpty)
            'sequenceProofs': report.sequenceProofs,
          if (report.callProofs.isNotEmpty) 'callProofs': report.callProofs,
          if (report.listProofs.isNotEmpty) 'listProofs': report.listProofs,
        }),
      );
    }
  }
}
