// Exercises the published entry points like a downstream Dart app.
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final root = Directory.systemTemp.createTempSync('contracts_consumer_');
  Future<String> run(List<String> args, {String? failure}) async {
    final result = await Process.run(
      Platform.resolvedExecutable,
      args,
      workingDirectory: root.path,
    );
    final log = '${result.stdout}${result.stderr}';
    final ok = failure == null
        ? result.exitCode == 0
        : result.exitCode != 0 && log.contains(failure);
    if (!ok) {
      throw StateError(
        'dart ${args.join(" ")} exited ${result.exitCode}\n$log',
      );
    }
    return result.stdout as String;
  }

  try {
    File('${root.path}/pubspec.yaml').writeAsStringSync('''
name: contracts_consumer
publish_to: none
environment:
  sdk: ^3.14.0
dev_dependencies:
  pur:
    path: ${jsonEncode(Directory.current.path)}
  build_runner: ^2.16.2
''');
    final source = File('${root.path}/lib/src/policy.dart')
      ..createSync(recursive: true);
    const valid = '''/// @ensures result >= 0
int floorAtZero(int x) => x < 0 ? 0 : x;
''';
    const build = ['run', 'build_runner', 'build'];
    const cli = ['run', 'pur', '--require-contracts'];
    await run(['pub', 'get', ...args]);
    await run(cli, failure: 'No contract');
    source.writeAsStringSync(valid);
    await run(cli);
    await run([...cli, '--write-lock']);
    source.writeAsStringSync('\n$valid');
    await run([...cli, '--check-lock']);
    source.writeAsStringSync(valid.replaceFirst('>= 0', '>= -1'));
    await run([...cli, '--check-lock'], failure: 'contract_removed');
    source.writeAsStringSync(valid);
    await run(build);
    source.writeAsStringSync(valid.replaceFirst('>= 0', '> 0'));
    final json = await run([...cli, '--json'], failure: 'ensures_failed');
    if (jsonDecode(json) case {
      'clauses': 1,
      'passed': false,
      'issues': [{'line': 1}],
    }) {
      stdout.writeln('The CLI found a failing contract in the consumer.');
    } else {
      throw StateError(json);
    }
    await run(build, failure: 'ensures_failed');
    source.writeAsStringSync(valid);
    await run(build);
    if (Directory('${root.path}/lib')
            .listSync(recursive: true)
            .whereType<File>()
            .length !=
        1) {
      throw StateError('The builder wrote to the source tree.');
    }
    stdout.writeln('Incremental build passed, failed and recovered.');
  } finally {
    root.deleteSync(recursive: true);
  }
}
