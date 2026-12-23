/// The build_runner entry point. No runtime code is generated.
library;

import 'dart:convert';

import 'package:build/build.dart';

import 'code_contracts.dart';

/// Builds cache-only reports and fails builds with contract issues.
Builder contractBuilder(BuilderOptions options) => const _ContractBuilder();

final class const _ContractBuilder() implements Builder {
  @override
  Map<String, List<String>> get buildExtensions => const {
    '.dart': ['.contracts.json'],
  };

  @override
  Future<void> build(BuildStep buildStep) async {
    final input = buildStep.inputId;
    final source = await buildStep.readAsString(input);
    final report = checkContracts(source, path: input.path);
    if (report.clauses == 0) return;
    for (final issue in report.issues) {
      log.severe(issue.toString());
    }
    if (report.passed) {
      await buildStep.writeAsString(
        input.changeExtension('.contracts.json'),
        jsonEncode({'path': input.path, 'clauses': report.clauses}),
      );
    }
  }
}
