import 'dart:io';

import 'package:pur/pur.dart';
import 'package:pur/src/regressions.dart';
import 'package:test/test.dart';

import 'induction_test.dart' show tally;

const _floor = '''
/// @ensures result >= 0
int floor(int x, {required bool enabled}) => enabled && x < 0 ? 0 : x;
''';

void main() {
  late Directory dir;
  late File input;
  late File manifest;
  setUp(() {
    dir = Directory.systemTemp.createTempSync('pur_witness_');
    addTearDown(() => dir.deleteSync(recursive: true));
    manifest = File('${dir.path}/pubspec.yaml')
      ..writeAsStringSync('name: demo\ndev_dependencies:\n  test: any\n');
    input = File('${dir.path}/lib/example.dart')..createSync(recursive: true);
  });

  RegressionWriter generate(String code) {
    input.writeAsStringSync(code);
    final writer = RegressionWriter(dir);
    checkContracts(code, path: 'lib/example.dart').issues.forEach(writer.add);
    return writer;
  }

  test('witness binds scalar inputs and the correct relation', () {
    final issue = checkContracts(_floor).issues.single;
    final w = issue.counterexample!;
    expect(w.inputs['enabled'], false);
    expect(w.actual, w.inputs['x']);
    expect(w.relation, '>=');
    expect(w.expected, 0);
    expect(w.actual, isNegative);
    expect(issue.toJson()['counterexample'], w.toJson());
    final output = generate(_floor);
    final code = File('${dir.path}/${output.paths.single}').readAsStringSync();
    expect(code, contains('subject.floor(${w.actual}, enabled: false)'));
    expect(code, contains('greaterThanOrEqualTo(0)'));
    expect(
      generate(_floor.replaceFirst('result >= 0', 'result == result + 1'))
          .paths,
      isEmpty,
    );
  });

  test('retains a regression when the implementation changes or a developer edits it', () {
    final bad = tally.replaceFirst('item >= 1', 'item >= 0');
    final path = generate(bad).paths.single;
    final testFile = File('${dir.path}/$path');
    expect(
      testFile.readAsStringSync(),
      contains('expect(subject.countPositive(<int>[0]), 0);'),
    );
    expect(generate(bad).paths.single, path);
    expect(generate(tally).paths, isEmpty);
    expect(testFile.existsSync(), isTrue);
    testFile.writeAsStringSync('// hand edited');
    final retry = generate(bad);
    expect(retry.paths, isEmpty);
    expect(retry.skipped.single, contains('Preserved'));
    expect(testFile.readAsStringSync(), '// hand edited');
  });

  test('rejects inaccessible and abstract examples without creating tests', () {
    for (final source in [
      _floor.replaceFirst('floor', '_private'),
      'part of demo;\n$_floor',
      tally.replaceFirst('if (keep)', 'if (keep && count == 0)'),
      '''
/// @ensures calls(repo.save) == 1
void run(Repo repo) {}
''',
      '''
/// @ensures calls(use) == xs.length
void run(List<String> xs, void Function(String) use) {}
''',
      '''
/// @requires xs.length > 200
/// @ensures calls(use) == xs.length
void run(List<int> xs, void Function(int) use) {}
''',
    ]) {
      final result = generate(source);
      expect(result.paths, isEmpty, reason: source);
      expect(result.skipped, hasLength(1), reason: source);
    }
    expect(Directory('${dir.path}/test').existsSync(), isFalse);
  });

  test(
    'selects flutter_test for a Flutter project and skips missing runners',
    () {
      manifest.writeAsStringSync('name: demo\n');
      expect(generate(_floor).skipped.single, contains('flutter_test'));
      manifest.writeAsStringSync(
        'name: demo\ndev_dependencies:\n  flutter_test:\n    sdk: flutter\n',
      );
      final path = generate(_floor).paths.single;
      expect(
        File('${dir.path}/$path').readAsStringSync(),
        contains("import 'package:flutter_test/flutter_test.dart';"),
      );
    },
  );

  test('does not follow a symlink out of the test directory', () {
    final target = Directory('${dir.path}/elsewhere')..createSync();
    Link('${dir.path}/test').createSync(target.path);
    expect(generate(_floor).skipped.single, contains('Unsafe'));
    expect(target.listSync(), isEmpty);
  }, skip: Platform.isWindows);

  test(
    'cannot generate imports from hostile manifest or source file names',
    () {
      manifest.writeAsStringSync(
        'name: "demo\' ;"\ndev_dependencies:\n  test: any\n',
      );
      expect(generate(_floor).paths, isEmpty);
      manifest.writeAsStringSync(
        'name: demo\ndev_dependencies:\n  test: any\n',
      );
      final writer = RegressionWriter(dir);
      for (final path in [
        "lib/bad'file.dart",
        "lib/bad\$file.dart",
        "external.dart",
      ]) {
        File('${dir.path}/$path').writeAsStringSync(_floor);
        writer.add(checkContracts(_floor, path: path).issues.single);
      }
      expect(writer.paths, isEmpty);
      expect(writer.skipped, hasLength(3));
    },
  );
}
