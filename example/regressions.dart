// Run from a checkout with 'dart run example/regressions.dart'.
// Each edit stays in memory. The checked Dart files are never overwritten.
import 'dart:io';

import 'package:pur/pur.dart';

void main() {
  String read(String name) =>
      File.fromUri(Platform.script.resolve(name)).readAsStringSync();

  void check(
    String path,
    String title,
    String source, {
    bool shouldFail = false,
  }) {
    final report = checkContracts(source, path: path);
    if (report.clauses == 0 ||
        (shouldFail
            ? report.issues.length != 1 ||
                  report.issues.single.code != 'mapping_failed'
            : !report.passed)) {
      throw StateError('Unexpected result for $title. ${report.issues}');
    }
    print('$title — ${shouldFail ? report.issues.single : "passed"}');
  }

  final catalog = read('errors.dart');
  check('errors.dart', 'Original catalog', catalog);
  check(
    'errors.dart',
    'Check the wrong view before offering retry',
    catalog.replaceFirst('if (view is RetryView)', 'if (view is Products)'),
    shouldFail: true,
  );

  final sales = read('collections.dart');
  check('collections.dart', 'Original sales report', sales);
  final swapped = sales
      .replaceFirst('whereType<Online>', 'whereType<Temporary>')
      .replaceFirst('whereType<InStore>', 'whereType<Online>')
      .replaceFirst('whereType<Temporary>', 'whereType<InStore>');
  final totalsOnly = swapped
      .split('\n')
      .where((line) => !line.contains('=> Revenue(channel:'))
      .join('\n');
  check(
    'collections.dart',
    'Swapped groups with only the total checked',
    totalsOnly,
  );
  check(
    'collections.dart',
    'Same swap with label rules',
    swapped,
    shouldFail: true,
  );
}
