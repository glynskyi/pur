// End-to-end test of the public verifier. No adapters, selector patches,
// release metadata or hand-written equations enter the proof.
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

const _source = 'lib/src/collections/iterable_sort.dart';
const _anchor = '  @useResult\n  List<T> sortedBy<';
const _contract = '  /// @ensures calls(selector) == length\n';

Future<String> _run(
  Directory cwd,
  List<String> args, {
  int expected = 0,
}) async {
  final r = await Process.run(
    Platform.resolvedExecutable,
    args,
    workingDirectory: cwd.path,
  );
  if (r.exitCode != expected) {
    throw StateError(
      'dart ${args.join(" ")} exited ${r.exitCode}\n${r.stdout}${r.stderr}',
    );
  }
  return r.stdout as String;
}

Future<Directory> _fixture(String path, String target, bool offline) async {
  final root = Directory(target)..createSync();
  File(p.join(path, 'pubspec.yaml')).copySync(p.join(target, 'pubspec.yaml'));
  for (final f in Directory(
    p.join(path, 'lib'),
  ).listSync(recursive: true, followLinks: false).whereType<File>()) {
    final copy = File(p.join(target, p.relative(f.path, from: path)));
    copy.parent.createSync(recursive: true);
    f.copySync(copy.path);
  }
  final file = File(p.join(target, _source));
  final source = file.readAsStringSync();
  if (_anchor.allMatches(source).length != 1) {
    throw StateError('Expected exactly one sortedBy declaration.');
  }
  file.writeAsStringSync(source.replaceFirst(_anchor, '$_contract$_anchor'));
  await _run(root, ['pub', 'get', if (offline) '--offline']);
  return root;
}

Future<void> main(List<String> options) async {
  final args = options.where((s) => s != '--offline').toList();
  if (args.length != 2) {
    throw ArgumentError('Pass original and fixed KTX package directories.');
  }
  final temp = Directory.systemTemp.createTempSync('pur_selector_');
  try {
    final offline = options.contains('--offline');
    final before = await _fixture(
      args.first,
      p.join(temp.path, 'before'),
      offline,
    );
    final after = await _fixture(
      args.last,
      p.join(temp.path, 'after'),
      offline,
    );
    final kernel = p.join(temp.path, 'pur.dill');
    await _run(Directory.current, [
      'compile',
      'kernel',
      'bin/pur.dart',
      '-o',
      kernel,
    ]);
    String? test;
    for (final solver in ['builtin', 'z3', 'cvc5']) {
      final cmd = [
        kernel,
        '--solver=$solver',
        '--json',
        '--generate-regressions',
        _source,
      ];
      final failure = await _run(before, cmd, expected: 1);
      if (jsonDecode(failure) case {
        'passed': false,
        'clauses': 1,
        'regressions': [String path],
        'skippedRegressions': [],
        'issues': [
          {
            'code': 'call_count_failed',
            'counterexample': {
              'inputs': {'this': [42]},
              'expected': 1,
              'actual': 0,
              'callback': 'selector',
            },
          },
        ],
      }) {
        if (test != null && path != test) {
          throw StateError('Backends generated different tests.');
        }
        test = path;
      } else {
        throw StateError(failure);
      }
      final success = await _run(after, cmd);
      if (jsonDecode(success) case {
        'passed': true,
        'clauses': 1,
        'regressions': [],
        'issues': [],
      }) {
        stdout.writeln(
          '$solver: singleton violates the original contract, fixed implementation proved.',
        );
      } else {
        throw StateError(success);
      }
    }
    final generated = File(p.join(before.path, test!));
    final replay = File(p.join(after.path, test));
    replay.parent.createSync(recursive: true);
    generated.copySync(replay.path);
    final command = ['test', '-r', 'expanded', test];
    final failure = await _run(before, command, expected: 1);
    if (!failure.contains('Expected: <1>') ||
        !failure.contains('Actual: <0>')) {
      throw StateError(
        'Expected an assertion failure on the call count.\n$failure',
      );
    }
    final success = await _run(after, command);
    if (!success.contains('All tests passed!')) throw StateError(success);
    stdout.writeln(generated.readAsStringSync());
    stdout.writeln(
      'The same generated Dart test failed with zero calls and then passed.',
    );
  } finally {
    temp.deleteSync(recursive: true);
  }
}
