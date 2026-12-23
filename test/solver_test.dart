import 'dart:convert';
import 'dart:io';

import 'package:build/build.dart';
import 'package:pur/builder.dart';
import 'package:pur/pur.dart';
import 'package:test/test.dart';

const _debit = '''
/// @requires amount >= 0 && amount <= credit
/// @ensures result == credit - amount
int debit(int credit, int amount) => credit - amount;
''';

void main() {
  test('the default API stays independent of external binaries', () async {
    final session = await PurVerifier.start();
    addTearDown(session.close);
    expect(session.solver, PurSolver.builtin);
    expect((await session.check(_debit)).passed, isTrue);
    expect(session.queries, 0);
    await session.close();
    await expectLater(session.check(_debit), throwsStateError);
  });

  test('builder accepts only known backends and bounded deadlines', () {
    for (final solver in PurSolver.values) {
      expect(
        contractBuilder(BuilderOptions({'solver': solver.name})),
        isA<Builder>(),
      );
    }
    for (final options in [
      {'solver': 'bad'},
      {'timeout_ms': 0},
      {'timeout_ms': 'foo'},
    ]) {
      expect(
        () => contractBuilder(BuilderOptions(options)),
        throwsArgumentError,
      );
    }
  });

  test('explicit missing solver is an error', () async {
    await expectLater(
      PurVerifier.start(solver: .z3, executable: 'pur-missing-6864'),
      throwsA(isA<SmtException>()),
    );
  });

  for (final backend in [PurSolver.z3, PurSolver.cvc5]) {
    final available = () {
      try {
        return Process.runSync(backend.name, ['--version']).exitCode == 0;
      } on ProcessException {
        return false;
      }
    }();
    group(
      backend.name,
      () {
        late PurVerifier session;
        setUp(() async {
          session = await PurVerifier.start(solver: backend);
        });
        tearDown(() async {
          await session.close();
        });
        test('checks the same declarations, witnesses and inventory', () async {
          final valid = await session.check(_debit);
          expect(valid.passed, isTrue);
          expect(valid.contracts, checkContracts(_debit).contracts);
          expect(session.queries, greaterThan(0));
          final wrong = await session.check(
            _debit.replaceFirst('=> credit - amount;', '=> credit;'),
            path: 'sample.dart',
          );
          final issue = wrong.issues.single;
          expect(issue.code, 'ensures_failed');
          expect(issue.path, 'sample.dart');
          final m = RegExp(r'credit=(\d+), amount=(\d+), result=(\d+)')
              .firstMatch(issue.message)!;
          final credit = BigInt.parse(m[1]!);
          final amount = BigInt.parse(m[2]!);
          final result = BigInt.parse(m[3]!);
          expect(
            amount > BigInt.zero && amount <= credit && result == credit,
            isTrue,
          );
        });
        test(
          'keeps contradictions, overflow and unreachable paths distinct',
          () async {
            for (final (code, diagnostic) in [
              (
                '/// @requires x < 0 && x >= 0\n/// @ensures true\nint f(int x)=>x;',
                'impossible_requires',
              ),
              (
                '/// @ensures result == x\nint f(int x)=>x+1-1;',
                'possible_overflow',
              ),
              (
                '/// @requires x >= 0\n/// @ensures result >= 0\nint f(int x)=>x<0 ? x-1 : x;',
                '',
              ),
              (
                '$_debit\n/// @ensures true\nint f(int x)=>debit(x,1);',
                'requires_failed',
              ),
              ('/// @ensures result < 0\nint f(int x)=>x;', 'ensures_failed'),
            ]) {
              final report = await session.check(code);
              expect(
                report.issues.map((i) => i.code),
                diagnostic.isEmpty ? <String>[] : [diagnostic],
                reason: code,
              );
            }
          },
        );
        test(
          'concrete and structural checks need no external arithmetic',
          () async {
            const code = '''
enum Speed() { low, high }
extension Level on Speed {
  /// @increasing
  int get value=> index*2;
}
/// @awaits api.save
Future<void> save()async{api.save();}
''';
            final r = await session.check(code);
            expect(r.issues.single.code, 'awaits_failed');
            expect(session.queries, 0);
          },
        );
      },
      skip: !available && Platform.environment['SMTLIB_REQUIRE_SOLVERS'] != '1'
          ? 'Install ${backend.name} for integration tests'
          : false,
    );
  }

  test(
    'CLI handles auto, explicit missing backend, bad options and JSON',
    () async {
      final empty = Directory.systemTemp.createTempSync('pur_path_');
      addTearDown(() => empty.deleteSync(recursive: true));
      Future<ProcessResult> cli(String option) => Process.run(
        Platform.resolvedExecutable,
        ['run', 'pur', option, '--json', 'example/main.dart'],
        environment: {'PATH': empty.path},
      );
      final auto = await cli('--solver=auto');
      expect(auto.exitCode, 0, reason: auto.stderr.toString());
      expect(
        jsonDecode(auto.stdout as String),
        containsPair('solver', 'builtin'),
      );
      final missing = await cli('--solver=z3');
      expect(missing.exitCode, 1);
      expect(
        jsonDecode(missing.stdout as String),
        containsPair('passed', false),
      );
      expect(missing.stdout, contains('solver_error'));
      expect((await cli('--solver=bogus')).exitCode, 64);
      expect((await cli('--timeout-ms=0')).exitCode, 64);
    },
    skip: Platform.isWindows,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
