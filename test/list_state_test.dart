import 'dart:io';

import 'package:pur/pur.dart';
import 'package:test/test.dart';

import '../example/list_state.dart' as app;
import '../example/partition.dart';

void main() {
  final source = File('example/list_state.dart').readAsStringSync();
  final startReverse = source.indexOf('/// @ensures permutation(xs, old(xs))');
  final startIncrement = source.indexOf('/// @requires forall(');
  final startMove = source.indexOf('/// @requires 0 <= from');
  final swap = source.substring(0, startReverse);
  final reverse = source.substring(startReverse, startIncrement);
  final inc = source.substring(startIncrement, startMove);
  final move = source.substring(startMove);
  const statement = 'xs.insert(to, xs.removeAt(from));';

  void ok(String code) {
    final r = checkContracts(code);
    expect(r.issues, isEmpty, reason: r.issues.join('\n'));
    expect(r.listProofs, hasLength(1));
  }

  void fails(String code, String error) {
    final r = checkContracts(code);
    expect(
      r.issues.map((x) => x.code),
      contains(error),
      reason: r.issues.join('\n'),
    );
    expect(r.listProofs, isEmpty);
    expect(r.loopProofs, isEmpty);
  }

  test('entry snapshot and frame survive swaps, including equal indices', () {
    ok(swap);
    ok(swap.replaceAll('List<int>', 'List<bool>'));
    ok(swap.replaceAll('List<int>', 'List<String>'));
    ok(swap.replaceAll('old(xs)[k]', 'old(xs[k])'));
    fails(
      swap.replaceFirst('xs[j] = saved;', 'xs[j] = xs[i];'),
      'list_permutation',
    );
    fails(
      swap.replaceFirst('final saved = xs[i];', 'final saved = xs[j];'),
      'list_permutation',
    );
    fails(
      swap.replaceFirst('xs[j] = saved;', 'xs[j] = saved + 0;'),
      'list_permutation',
    );
    fails(swap.replaceFirst('xs[j] = saved;', 'return;'), 'list_permutation');
    fails(
      swap.replaceFirst('i < xs.length', 'i <= xs.length'),
      'index_out_of_bounds',
    );
    fails(swap.replaceFirst('old(xs)[j]', 'old(xs)[i]'), 'unproved_exit');
    fails(
      swap.replaceFirst('xs[i] = xs[j];', 'xs[i] = xs[j]; if (i != j) return;'),
      'list_permutation',
    );
  });

  test('equal values cannot disguise losing one of two occurrences', () {
    const equalValues = """
/// @requires xs.length == 2 && xs[0] == xs[1]
/// @ensures permutation(xs)
void copy(List<int> xs){xs[1]=xs[0];}
""";
    fails(equalValues, 'list_permutation');
    ok(
      equalValues.replaceFirst(
        'xs[1]=xs[0];',
        'if(xs[0] != xs[1]) xs[1]=xs[0];',
      ),
    );
    ok(
      equalValues.replaceFirst(
        'xs[1]=xs[0];',
        'final t=xs[1]; xs[1]=0; xs[1]=t;',
      ),
    );
  });
  test(
    'reversal needs exact positions, a frame and an inductive permutation',
    () {
      ok(reverse);
      ok(
        reverse.replaceFirst(
          '// @invariant 0',
          '// @invariant permutation(xs)\n  // @invariant 0',
        ),
      );
      fails(
        reverse.replaceFirst('xs[hi] = saved;', 'xs[hi] = xs[lo];'),
        'list_permutation',
      );
      fails(
        reverse.replaceFirst('xs[hi] = saved;', 'continue;'),
        'list_permutation',
      );
      fails(
        reverse.replaceFirst('xs[hi] = saved;', 'break;'),
        'list_permutation',
      );
      fails(
        reverse.replaceFirst('lo + 1 < hi', 'lo + 2 < hi'),
        'unproved_exit',
      );
      fails(
        reverse
            .replaceFirst('xs[lo] = xs[hi];', 'xs[lo] = xs[lo];')
            .replaceFirst('xs[hi] = saved;', ''),
        'invariant_step',
      );
      fails(
        reverse.replaceFirst(
          '// @invariant forall(lo, hi, (k) => xs[k] == old(xs)[k])',
          '',
        ),
        'invariant_step',
      );
      fails(reverse.replaceFirst('old(xs)[k]', 'old(xs[lo])'), 'unsupported');
    },
  );
  test('permutation balance is carried through nested loops and branches', () {
    const body = """
/// @ensures permutation(xs)
void sweep(List<int> xs) {
  // @invariant 0 <= i && i <= xs.length
  for(var i=0;i<xs.length;i++) {
    // @invariant i <= j && j <= xs.length
    for(var j=i;j<xs.length;j++) {
      if(xs[i] <= xs[j]) continue;
      final t=xs[i];
      xs[i]=xs[j];
      xs[j]=t;
    }
  }
}
""";
    ok(body);
    fails(body.replaceFirst('xs[j]=t;', 'xs[j]=xs[i];'), 'list_permutation');
    fails(body.replaceFirst('xs[j]=t;', 'break;'), 'list_permutation');
  });
  test('arithmetic updates use an independent arbitrary head, with overflow checks', () {
    ok(inc);
    fails(inc.substring(inc.indexOf('/// @ensures')), 'possible_overflow');
    fails(inc.replaceFirst('xs[i] + 1;', 'xs[i] + 0;'), 'invariant_step');
    fails(inc.replaceFirst('xs[i] + 1;', 'xs[i] + 2;'), 'possible_overflow');
    fails(
      inc.replaceFirst('xs[i] + 1;', 'xs[i] + 1; return;'),
      'unproved_exit',
    );
    fails(
      inc.replaceFirst('xs[i] + 1;', 'xs[i] + 1; xs[i]=xs[i]+1;'),
      'possible_overflow',
    );
    fails(inc.replaceFirst('old(xs)[k] + 1', 'xs[k] + 1'), 'unproved_exit');
  });
  test('insert destination is checked after evaluating the removal', () {
    ok(move);
    ok(
      move.replaceFirst(
        statement,
        'final item=xs.removeAt(from); xs.insert(to,item);',
      ),
    );
    ok(move.replaceFirst(statement, 'if(from==to) return; $statement'));
    fails(
      move.replaceFirst('xs.insert(to,', 'xs.insert(xs.length,'),
      'index_out_of_bounds',
    );
    fails(
      move.replaceFirst('to < xs.length', 'to <= xs.length'),
      'index_out_of_bounds',
    );
    fails(
      move.replaceFirst('xs.removeAt(from)', 'xs.removeAt(to)'),
      'unproved_exit',
    );
    fails(
      move.replaceFirst(statement, 'xs.removeAt(from);'),
      'list_permutation',
    );
    fails(
      move.replaceFirst(
        statement,
        'final item=xs.removeAt(from); xs.insert(to,xs[0]);',
      ),
      'index_out_of_bounds',
    );
    fails(
      move.replaceFirst(statement, 'xs.insert(from, xs.removeAt(to));'),
      'unproved_exit',
    );
    fails(
      move.replaceFirst(
        statement,
        'final item=xs[from]; xs[from]=xs[to]; xs[to]=item;',
      ),
      'unproved_exit',
    );
    fails(
      move.replaceFirst(statement, 'xs.insert(to, xs[from]);'),
      'possible_overflow',
    );
    ok("""
/// @requires xs.length > 0
/// @ensures permutation(xs)
/// @ensures xs[xs.length-1] == old(xs[0])
void rotate(List<int> xs){xs.insert(xs.length - 1, xs.removeAt(0));}
""");
  });
  test('origin distinguishes equal values and survives indexed stores', () {
    const identity = """
/// @requires xs.length == 2 && xs[0] == xs[1]
/// @ensures permutation(xs)
/// @ensures xs[1] == old(xs)[0]
/// @ensures originalIndex(xs[1]) == 0
void reorder(List<int> xs){final a=xs[0];xs[0]=xs[1];xs[1]=a;}
""";
    ok(identity);
    final noChange = identity.replaceFirst(
      'final a=xs[0];xs[0]=xs[1];xs[1]=a;',
      '',
    );
    fails(noChange, 'unproved_exit');
    ok(noChange.replaceFirst('/// @ensures originalIndex(xs[1]) == 0', ''));
    fails(
      identity.replaceFirst('originalIndex(xs[1])', 'originalIndex(1)'),
      'unsupported',
    );
    fails(
      identity.replaceFirst('originalIndex(xs[1])', 'originalIndex(xs[2])'),
      'index_out_of_bounds',
    );
    ok(
      reverse
          .replaceAll(
            'xs[k] == old(xs)[xs.length - 1 - k]',
            'originalIndex(xs[k]) == xs.length - 1 - k',
          )
          .replaceAll('xs[k] == old(xs)[k]', 'originalIndex(xs[k]) == k'),
    );
    fails("""
/// @requires xs.length == 1
/// @ensures originalIndex(xs[0]) == 0
void replace(List<int> xs){xs[0]=1;}
""", 'unproved_exit');
  });

  test(
    'the original length is frozen across changes to the current length',
    () {
      const shrink = """
/// @requires xs.isNotEmpty
/// @ensures xs.length + 1 == old(xs.length)
/// @ensures forall(0, xs.length, (k) => originalIndex(xs[k]) == k + 1)
void dropFirst(List<int> xs){xs.removeAt(0);}
""";
      ok(shrink);
      fails(
        shrink.replaceFirst('old(xs.length)', 'xs.length'),
        'unproved_exit',
      );
      fails(
        shrink.replaceFirst('removeAt(0)', 'removeAt(xs.length - 1)'),
        'unproved_exit',
      );
      const roll = """
/// @ensures permutation(xs)
void roll(List<int> xs, int n){
  if (xs.isEmpty || n<1) return;
  // @invariant 0 <= i && i <= n
  for(var i=0;i<n;++i) {
    final t=xs.removeAt(0);
    xs.insert(xs.length,t);
  }
}""";
      ok(roll);
      fails(
        roll.replaceFirst('xs.insert(xs.length,t);', 'continue;'),
        'list_permutation',
      );
    },
  );

  test('a model copy moves the value of every final field', () {
    const project = """
class const Stop(final int id, final String? name);
/// @requires xs.length == 2
/// @ensures permutation(xs)
/// @ensures xs[1].id == old(xs)[0].id && xs[0].name == old(xs[1].name)
void turn(List<Stop> xs) {xs.insert(1,xs.removeAt(0));}
""";
    ok(project);
    fails(project.replaceFirst('xs.insert(1', 'xs.insert(0'), 'unproved_exit');
    fails(project.replaceFirst('String?', 'double?'), 'unsupported');
  });

  test('fail closed on aliases, unknown calls, invalid snapshots and partial evidence', () {
    fails(
      move.replaceFirst('List<T> xs,', 'List<T> xs, List<T> b,'),
      'unsupported',
    );
    fails(
      move.replaceFirst(
        statement,
        'final tmp=xs; tmp.insert(to,tmp.removeAt(from));',
      ),
      'unsupported',
    );
    fails(move.replaceFirst(statement, 'xs.sort();'), 'unsupported');
    fails(
      move.replaceFirst('permutation(xs)', 'permutation(xs, xs)'),
      'invalid_contract',
    );
    fails(
      move.replaceFirst('permutation(xs)', '!permutation(xs)'),
      'unsupported',
    );
    fails(move.replaceFirst('0 <= from', '0 <= old(from)'), 'invalid_contract');
    fails(
      swap.replaceFirst('xs[j] = saved;', 'xs[j] += saved;'),
      'unsupported',
    );
    fails(
      swap.replaceFirst('xs[j] = saved;', 'xs[j] = old(xs)[i];'),
      'unsupported',
    );
    fails(swap.replaceFirst('old(xs)[j]', 'old(saved)'), 'unsupported');
    fails(
      swap.replaceFirst('old(xs)[j]', 'old(xs)[xs.length]'),
      'index_out_of_bounds',
    );
  });
  test(
    'real examples agree with a separate positional reference on small lists',
    () {
      for (var n = 0; n < 9; n++) {
        final values = List.generate(n, (i) => i % 3);
        final reversed = [...values];
        app.reverse(reversed);
        expect(reversed, values.reversed.toList());
        app.incrementAll(reversed);
        expect(reversed, values.reversed.map((x) => x + 1).toList());
        for (var i = 0; i < n; i++) {
          for (var j = 0; j < n; j++) {
            final swapped = [...values];
            app.swap(swapped, i, j);
            expect(
              swapped,
              List.generate(
                n,
                (k) =>
                    values[k == i
                        ? j
                        : k == j
                        ? i
                        : k],
              ),
            );
            final items = List.generate(n, (k) => Object());
            final copy = [...items];
            app.move(copy, i, j);
            expect(
              copy,
              List.generate(
                n,
                (k) =>
                    items[k == j
                        ? i
                        : k >= i && k < j
                        ? k + 1
                        : k > j && k <= i
                        ? k - 1
                        : k],
              ),
            );
          }
        }
      }
    },
  );

  test('two-way partition proves the split and conserves multiplicities', () {
    final code = File('example/partition.dart').readAsStringSync();
    ok(code);
    fails(
      code.replaceFirst('if (xs[left] < limit)', 'if (xs[left] <= limit)'),
      'invariant_step',
    );
    fails(
      code.replaceFirst('xs[right] = value;', 'xs[right] = xs[left];'),
      'list_permutation',
    );
    fails(code.replaceFirst('left++;', ''), 'no_progress');
    fails(
      code.replaceFirst('return left;', 'return xs.length;'),
      'unproved_exit',
    );
    for (final input in <List<int>>[
      [],
      [2],
      [3, 1, 1, 3, 2, 2],
      [5, 4, 3, 2, 1],
    ]) {
      for (var bound = 0; bound < 7; bound++) {
        final xs = [...input];
        final cut = partition(xs, bound);
        expect(cut, input.where((x) => x < bound).length);
        expect(xs.take(cut), everyElement(lessThan(bound)));
        expect(xs.skip(cut), everyElement(greaterThanOrEqualTo(bound)));
        expect(xs, unorderedEquals(input));
      }
    }
  });

  for (final solver in [PurSolver.builtin, PurSolver.z3, PurSolver.cvc5]) {
    test(
      '$solver validates the same contracts and rejects broken moves',
      () async {
        final v = await PurVerifier.start(solver: solver);
        addTearDown(v.close);
        final r = await v.check(source);
        expect(r.issues, isEmpty);
        expect(r.listProofs.map((p) => p.declaration), [
          'swap',
          'reverse',
          'incrementAll',
          'move',
        ]);
        expect(r.listProofs.last.requiresGrowable, isTrue);
        expect(r.listProofs.first.requiresGrowable, isFalse);
        expect(r.listProofs.map((p) => p.permutation), [
          true,
          true,
          false,
          true,
        ]);
        expect(r.listProofs.last.operations, ['removeAt', 'insert']);
        expect(r.loopProofs, hasLength(2));
        for (final (bad, error) in [
          (
            reverse.replaceFirst('xs[hi] = saved;', 'xs[hi] = xs[lo];'),
            'list_permutation',
          ),
          (
            move.replaceFirst('xs.removeAt(from)', 'xs.removeAt(to)'),
            'unproved_exit',
          ),
          (inc.replaceFirst('xs[i] + 1;', 'xs[i];'), 'invariant_step'),
        ]) {
          final checked = await v.check(bad);
          expect(checked.issues.single.code, error);
          expect(checked.listProofs, isEmpty);
        }
      },
      skip:
          solver != PurSolver.builtin &&
          Platform.environment['SMTLIB_REQUIRE_SOLVERS'] != '1',
    );
  }
}
