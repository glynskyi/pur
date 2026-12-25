// Breaks working algorithms, asks Pur about every variant, then compiles the
// accepted ones and runs them on all short inputs. An accepted program that
// violates its contract is a false proof. A few rejected programs run too:
// if none of those failed, the runtime check itself would be worthless.
//
//   dart run tool/mutations/run.dart [name prefix]
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:pur/pur.dart';

import 'loops.dart';
import 'mutate.dart';
import 'sorts.dart';

// Also works after `dart compile exe`, which starts faster on a busy machine.
final _dart = p.basename(Platform.resolvedExecutable).startsWith('dart')
    ? Platform.resolvedExecutable
    : 'dart';

/// Source with functions named F, G or H. [oracle] is a Dart expression of
/// type String? that calls F and describes the first violation.
final class const Template(
  final String name,
  final String source,
  final Set<String> names, {
  required final String oracle,
  final int stride = 1,
});

typedef Verdicts = ({
  int checks,
  List<String> accepted,
  List<String> rejected,
  Map<String, int> codes,
});

Verdicts judge(Template t) {
  final accepted = <String>[], rejected = <String>[];
  final codes = <String, int>{};
  final all = variants(t.source, t.names, stride: t.stride);
  for (final source in all) {
    final report = checkContracts(source);
    if (report.passed && report.clauses > 0) {
      accepted.add(source);
    } else {
      final code = report.issues.first.code;
      codes[code] = (codes[code] ?? 0) + 1;
      if (code != 'syntax' && code != 'unsupported') rejected.add(source);
    }
  }
  if (!accepted.contains(t.source)) {
    final known = checkContracts(t.source).issues;
    // Some flags cannot hold for an algorithm, such as a stable selection.
    if (known.any(
      (i) => i.code != 'stability_unproved' && i.code != 'sort_order',
    )) {
      stdout.writeln('${t.name}: original rejected: ${known.first}');
    }
  }
  return (
    checks: all.length,
    accepted: accepted,
    rejected: rejected,
    codes: codes,
  );
}

Future<List<R>> _pool<T, R>(List<T> work, R Function(T) run) async {
  final out = List<R?>.filled(work.length, null);
  var next = 0;
  // Leave most of the machine to its owner.
  final workers = max(1, min(4, Platform.numberOfProcessors ~/ 2));
  await Future.wait([
    for (var w = 0; w < workers; w++)
      () async {
        while (next < work.length) {
          final i = next++;
          final item = work[i];
          out[i] = await Isolate.run(() => run(item));
        }
      }(),
  ]);
  return out.cast<R>();
}

/// Compiles all [programs] into one file. Mutations are textual, so drop the
/// ill-typed ones and compile the rest again.
Future<List<(int, String?)>> execute(
  Directory dir,
  List<(Template, String)> programs,
) async {
  final file = File('${dir.path}/check.dart');
  final runtime = File('tool/mutations/runtime.dart').readAsStringSync();
  var kept = [for (final (i, program) in programs.indexed) (i, program)];
  for (var attempt = 0; attempt < 4; attempt++) {
    final out = StringBuffer(runtime);
    final starts = <int>[];
    var line = '\n'.allMatches(runtime).length;
    for (final (i, (_, source)) in kept) {
      starts.add(line);
      // Budgets turn an accidental endless loop into an exception.
      final code = source
          .replaceAll(RegExp(r'\) \{'), ') { tick();')
          .replaceAllMapped(RegExp(r'\b([FGH])(?=[<(])'), (m) => '${m[1]}$i');
      out.writeln(code);
      line += '\n'.allMatches(code).length + 1;
    }
    out.writeln('void main() {');
    for (final (i, (t, _)) in kept) {
      final call = t.oracle.replaceAllMapped(
        RegExp(r'\b([FGH])(?=[<(])'),
        (m) => '${m[1]}$i',
      );
      out.writeln('  report($i, () => $call);');
    }
    out.writeln('}');
    file.writeAsStringSync('$out');
    final run = await Process.run(_dart, [file.path]);
    if (run.exitCode == 0) {
      return [
        for (final line in const LineSplitter().convert('${run.stdout}'))
          if (jsonDecode(line) case [final int i, final String? why]) (i, why),
      ];
    }
    final bad = <int>{};
    for (final m in RegExp(
      r'check\.dart:(\d+):\d+: Error',
    ).allMatches('${run.stderr}')) {
      final at = int.parse(m[1]!) - 1;
      bad.add(starts.lastIndexWhere((s) => s <= at));
    }
    if (bad.isEmpty) throw StateError('${run.stderr}');
    kept = [
      for (final (i, k) in kept.indexed)
        if (!bad.contains(i)) k,
    ];
  }
  throw StateError('The accepted programs do not compile.');
}

Future<void> main(List<String> args) async {
  final clock = Stopwatch()..start();
  final templates = [
    for (final t in [...sorts, ...loopTemplates(), ...listTemplates()])
      if (args.isEmpty || args.any(t.name.startsWith)) t,
  ];
  final verdicts = await _pool(templates, judge);
  final random = Random(7);
  final accepted = <(Template, String)>[], rejected = <(Template, String)>[];
  var checks = 0;
  for (final (i, v) in verdicts.indexed) {
    checks += v.checks;
    accepted.addAll(v.accepted.map((s) => (templates[i], s)));
    rejected.addAll(
      (v.rejected..shuffle(random)).take(12).map((s) => (templates[i], s)),
    );
    stdout.writeln(
      '${templates[i].name}: ${v.checks} variants, '
      '${v.accepted.length} accepted, ${v.codes}',
    );
  }
  final dir = Directory.systemTemp.createTempSync('pur-mutations');
  try {
    final good = await execute(dir, accepted);
    final wrong = [
      for (final (i, why) in good)
        if (why != null) (i, why),
    ];
    for (final (i, why) in wrong) {
      stdout.writeln('FALSE PROOF ${accepted[i].$1.name}: $why');
      stdout.writeln(accepted[i].$2);
    }
    final control = await execute(dir, rejected);
    final caught = control.where((r) => r.$2 != null).length;
    stdout.writeln(
      '$checks variants. ${good.length} accepted programs ran, '
      '${wrong.length} false proofs. Control: $caught of ${control.length} '
      'rejected programs fail at run time. ${clock.elapsed.inSeconds}s',
    );
    if (wrong.isNotEmpty || good.isEmpty || caught * 2 < control.length) {
      exitCode = 1;
    }
  } finally {
    dir.deleteSync(recursive: true);
  }
}
