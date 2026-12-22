import 'dart:convert';
import 'dart:io';

import 'package:code_contracts/code_contracts.dart';
import 'package:path/path.dart' as p;

const _usage = '''
Usage: dart run code_contracts [options] [files or directories...]
Scans lib/ by default. Directories are searched recursively.
  --json             Print a machine-readable report
  --require-contracts Fail if no contract clauses are found
  -h, --help         Print this help
''';

void main(List<String> args) {
  if (args.contains('--help') || args.contains('-h')) {
    stdout.write(_usage);
    return;
  }
  final paths = <String>[];
  for (final arg in args) {
    if (arg == '--json' || arg == '--require-contracts') continue;
    if (arg.startsWith('-')) {
      stderr.writeln('Unknown option $arg\n$_usage');
      exitCode = 64;
      return;
    }
    paths.add(arg);
  }
  try {
    final files = <String>{};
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
    var clauses = 0;
    for (final path in files.toList()..sort()) {
      final report = checkContracts(
        File(path).readAsStringSync(),
        path: p.relative(path),
      );
      clauses += report.clauses;
      issues.addAll(report.issues);
    }
    final empty = args.contains('--require-contracts') && clauses == 0;
    if (empty || issues.isNotEmpty) exitCode = 1;
    if (args.contains('--json')) {
      stdout.writeln(
        jsonEncode({
          'files': files.length,
          'clauses': clauses,
          'passed': exitCode == 0,
          'issues': issues,
        }),
      );
    } else {
      issues.forEach(stderr.writeln);
      if (empty) stderr.writeln('No /// @contract clauses found.');
      stdout.writeln(
        '$clauses clauses in ${files.length} Dart files, ${issues.length} issues.',
      );
    }
  } on FileSystemException catch (error) {
    stderr.writeln(error);
    exitCode = 66;
  }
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
