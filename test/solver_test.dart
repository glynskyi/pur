import 'dart:convert';
import 'dart:io';

import 'package:build/build.dart';
import 'package:pur/builder.dart';
import 'package:pur/pur.dart';
import 'package:test/test.dart';

import '../example/solver.dart' as orders;
import 'bucket_fixture.dart' as bucket_cases;
import 'call_count_test.dart' as counts show forwarded, worker, brokenWorker;
import 'induction_test.dart' as induction show tally, total, maximum;
import 'success_test.dart' as success show guarded, guard;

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
        contractBuilder(
          BuilderOptions({'solver': solver.name, 'modular': true}),
        ),
        isA<Builder>(),
      );
    }
    for (final options in [
      {'solver': 'bad'},
      {'modular': 'false'},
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

  test('variable products need an explicit capability in the default mode', () {
    final issue = checkContracts(orders.source).issues.single;
    expect(issue.code, 'unsupported');
    expect(issue.message, contains('--solver=z3'));
  });
  test(
    'primary constructor fields are inputs only for immutable getter reads',
    () {
      const sample = '''
class Price(final int cents, final bool paid) {
  /// @requires cents >= 0
  /// @ensures result == (paid ? 0 : cents)
  int get remaining => paid ? 0 : this.cents;
}''';
      expect(checkContracts(sample).issues, isEmpty);
      for (final mutation in [
        sample.replaceFirst('final int', 'var int'),
        sample.replaceFirst('int get', 'static int get'),
        sample.replaceFirst('this.cents', 'some.cents'),
      ]) {
        expect(checkContracts(mutation).passed, isFalse);
      }
    },
  );
  test('unknown from the solver is an inconclusive issue', () async {
    final dir = Directory.systemTemp.createTempSync('pur_unknown_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final script = File('${dir.path}/fake');
    script.writeAsStringSync(r'''#!/bin/sh
while read -r line; do
  case "$line" in
    "(echo "*) echo "smtlib-end" ;;
    "(check-sat)") echo unknown ;;
    "(exit)") exit 0 ;;
  esac
done
''');
    await Process.run('chmod', ['+x', script.path]);
    final v = await PurVerifier.start(solver: .z3, executable: script.path);
    addTearDown(v.close);
    final r = await v.check(_debit);
    expect(r.issues.single.code, 'inconclusive');
    expect(r.issues.single.message, contains('unknown'));
  }, skip: Platform.isWindows);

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
        test('checks success reachability and a negative reply', () async {
          final ok = await session.check(success.guarded);
          expect(ok.issues, isEmpty);
          expect(ok.successProofs.single.outcome, 'emit Saved');
          expect(session.queries, greaterThanOrEqualTo(2));
          final bad = await session.check(
            success.guarded.replaceFirst(
              success.guard,
              'if (r.hasError) throw Error();',
            ),
          );
          expect(bad.issues.single.code, 'success_unproved');
          expect(bad.successProofs, isEmpty);
        });
        test(
          'checks callback multiplicity across one imported helper',
          () async {
            final good = await session.check(
              counts.forwarded,
              imports: {'worker.dart': counts.worker},
            );
            expect(good.issues, isEmpty);
            final bad = await session.check(
              counts.forwarded,
              imports: {'worker.dart': counts.brokenWorker},
            );
            expect(bad.issues.single.counterexample?.inputs, {
              'this': [42],
            });
            expect(session.queries, greaterThan(0));
          },
        );
        test('proves induction and refutes an inclusive boundary', () async {
          for (final code in [
            induction.tally,
            induction.total,
            induction.maximum,
          ]) {
            expect((await session.check(code)).issues, isEmpty);
          }
          final broken = induction.tally.replaceFirst('item >= 1', 'item >= 0');
          final issue = (await session.check(broken)).issues.single;
          expect(issue.counterexample?.inputs['xs'], [0]);
        });
        test(
          'proves a filtered projection and refutes an endpoint change',
          () async {
            const code = '''
/// @ensures result == [for (final x in xs) if (0 <= x && x < limit) x + 1]
List<int> pages(List<int> xs, int limit) =>
  xs.where((n) => n < limit && n >= 0).map((i) => 1 + i).toList();
''';
            expect((await session.check(code)).issues, isEmpty);
            expect(session.queries, greaterThan(0));
            final bad = await session.check(
              code.replaceFirst('n >= 0', 'n > 0'),
            );
            expect(bad.issues.single.code, 'ensures_failed');
            expect(bad.issues.single.message, contains('element=0'));
          },
        );
        test(
          'checks bucket coverage and returns a concrete missing key',
          () async {
            final good = await session.check(bucket_cases.daily);
            expect(good.issues, isEmpty);
            expect(session.queries, 3);
            final bad = await session.check(
              bucket_cases.daily.replaceFirst('d <= 31', 'd < 31'),
            );
            expect(bad.issues.single.message, contains('day=31'));
          },
        );
        test(
          'proves an order total and checks a counterexample to overbilling',
          () async {
            final r = await session.check(orders.source);
            expect(r.issues, isEmpty);
            final mutation = orders.source.replaceFirst(
              '=> units *',
              '=> (units + 1) *',
            );
            final wrong = (await session.check(mutation)).issues.single;
            expect(wrong.code, 'ensures_failed');
            final match = RegExp(r'units=(\d+), unitPrice=(\d+), result=(\d+)')
                .firstMatch(wrong.message)!;
            final units = int.parse(match[1]!);
            final price = int.parse(match[2]!);
            final result = int.parse(match[3]!);
            expect(result, (units + 1) * price);
            expect(result, isNot(units * price));
          },
        );
        test(
          'checks multiplication overflow at the operation itself',
          () async {
            const sample = '''
/// @requires units == 2 && price == 4611686018427387904
/// @ensures result == 0
int total(int units,int price)=>units*price-units*price;''';
            final r = await session.check(sample);
            expect(r.issues.single.code, 'possible_overflow');
          },
        );
        test(
          'handles negative products, nested calls and constrained branches',
          () async {
            const sample = '''
/// @requires a >= -10 && a <= 10 && b >= -5 && b <= 5
/// @ensures result == a*b
int multiply(int a,int b)=>a*b;
/// @requires a >= -10 && a <= 10 && b >= -5 && b <= 5
/// @ensures result >= 0 && result <= 50
int absTotal(int a,int b){
  final total=multiply(a,b);
  return total<0 ? -total : total;
}''';
            expect((await session.check(sample)).issues, isEmpty);
          },
        );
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
