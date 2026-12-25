import 'dart:io';

import 'package:pur/pur.dart';
import 'package:test/test.dart';

import '../example/checked_calls.dart';

void main() {
  final orders = File('example/checked_calls.dart').readAsStringSync();

  ContractReport ok(String source, {bool modular = false}) {
    final r = checkContracts(source, modular: modular);
    expect(r.issues, isEmpty, reason: r.issues.join('\n'));
    return r;
  }

  ContractReport fails(String source, String code, {bool modular = false}) {
    final r = checkContracts(source, modular: modular);
    expect(
      r.issues.map((i) => i.code),
      contains(code),
      reason: r.issues.join('\n'),
    );
    return r;
  }

  test('the checked example selects the first late order with duplicates', () {
    for (final xs in <List<int>>[
      [],
      [0],
      [1, 2],
      [4, 2, 1, 2, 3],
      [3, 3, 3],
      [5, 6, 8, 2],
    ]) {
      for (var now = -1; now <= 10; now++) {
        final copy = [...xs];
        final i = xs.indexWhere((d) => d < now);
        expect(prioritizeLate(copy, now), i >= 0);
        expect(copy, i < 0 ? xs : [xs[i], ...xs.take(i), ...xs.skip(i + 1)]);
      }
    }
  });

  for (final solver in [PurSolver.builtin, PurSolver.z3, PurSolver.cvc5]) {
    test(
      '$solver verifies the chain, detects missing guards, weak and false guarantees',
      () async {
        final v = await PurVerifier.start(solver: solver);
        addTearDown(v.close);
        final report = await v.check(orders);
        expect(report.issues, isEmpty);
        expect(report.callProofs.map((p) => p.callee), [
          'firstLate',
          'promote',
        ]);
        expect(report.callProofs.last.toJson(), {
          'caller': 'prioritizeLate',
          'callee': 'promote',
          'line': 10,
          'column': 3,
          'requires': 1,
          'ensures': 2,
        });
        expect(report.listProofs.first.requiresGrowable, isTrue);
        expect(report.loopProofs.single.declaration, 'firstLate');
        expect(report.callProofs.clear, throwsUnsupportedError);
        for (final (before, after, code) in [
          ('if (index == -1) return false;', '', 'requires_failed'),
          ('/// @ensures originalIndex(items[0]) == from', '', 'unproved_exit'),
          (
            'items.insert(0, items.removeAt(from));',
            'items.removeAt(from);',
            'unproved_callee',
          ),
          ('xs[i] < cutoff', 'xs[i] <= cutoff', 'unproved_callee'),
          ('from: index', 'from: 0', 'unproved_exit'),
        ]) {
          final r = await v.check(orders.replaceFirst(before, after));
          expect(
            r.issues.map((i) => i.code),
            contains(code),
            reason: '$before: ${r.issues}',
          );
          expect(r.callProofs, isEmpty);
          expect(
            r.listProofs.map((p) => p.declaration),
            isNot(contains('prioritizeLate')),
          );
          if (code == 'requires_failed') {
            expect(r.issues.single.line, 10);
            expect(r.issues.single.message, contains('from < items.length'));
          }
        }
        final fresh = await v.check(orders);
        expect(fresh.callProofs, hasLength(2));
      },
      skip:
          solver != PurSolver.builtin &&
          Platform.environment['SMTLIB_REQUIRE_SOLVERS'] != '1',
    );
  }

  const scalar = '''
/// @ensures result == (price > credit ? credit : credit - price)
/// @requires price >= 0 && credit >= 0
int pay(int credit, int price) {
  if (price > credit) return credit;
  return debit(amount: price, credit);
}
/// @requires amount >= 0 && amount <= balance
/// @ensures result == balance - amount
int debit(int balance, {required int amount}) => balance - amount;
''';

  test(
    'strict scalar mode needs the public guarantee even for the same body',
    () {
      expect(ok(scalar, modular: true).callProofs.single.callee, 'debit');
      final weak = scalar.replaceFirst(
        'result == balance - amount',
        'result >= 0',
      );
      expect(ok(weak).callProofs, isEmpty);
      fails(weak, 'unproved_exit', modular: true);
      fails(
        scalar.replaceFirst('if (price > credit) return credit;', ''),
        'requires_failed',
        modular: true,
      );
      fails(
        scalar.replaceFirst('amount: price, credit', 'credit'),
        'unsupported',
        modular: true,
      );
      fails(
        scalar.replaceFirst('amount: price, credit', 'amount: true, credit'),
        'unsupported',
        modular: true,
      );
    },
  );

  const move = '''
/// @requires 0 <= i && i < xs.length
/// @requires 0 <= j && j < xs.length
/// @ensures permutation(xs)
/// @ensures originalIndex(xs[j]) == i
void move<T>(List<T> xs, int i, int j) {
  xs.insert(j, xs.removeAt(i));
}
''';

  const guard = '''
/// @ensures permutation(cards)
/// @ensures result == (0 <= i && i < cards.length && 0 <= j && j < cards.length)
/// @ensures !result || originalIndex(cards[j]) == i
/// @ensures result || forall(0, cards.length, (k) => originalIndex(cards[k]) == k)
bool drag(List<int> cards, int i, int j) {
  if (i < 0 || j < 0 || i >= cards.length || j >= cards.length) return false;
  if (i != j) move(cards, i, j);
  return true;
}
''';

  test('a scalar helper can advance the cursor without changing the list', () {
    const source = '''
/// @requires i < 9223372036854775807
/// @ensures result == i + 1
int next(int i) => i + 1;
/// @ensures result == old(values).length
/// @ensures forall(0, values.length, (k) => values[k] == old(values)[k])
int count(List<int> values) {
  var i = 0;
  // @invariant 0 <= i && i <= values.length
  while (i < values.length) {
    i = next(i);
  }
  return i;
}
''';
    expect(ok(source).callProofs.single.callee, 'next');
    fails(
      source.replaceFirst('i < 9223372036854775807', 'i < 5'),
      'requires_failed',
    );
  });

  test('void expression bodies compose with named list arguments', () {
    const source = '''
/// @requires values.length > 0
/// @ensures permutation(values)
void sendLast(List<int> values) => front(xs: values, at: values.length - 1);
/// @requires 0 <= at && at < xs.length
/// @ensures permutation(xs)
void front({required List<int> xs, required int at}) => xs.insert(0, xs.removeAt(at));
''';
    expect(ok(source).listProofs.first.requiresGrowable, isTrue);
    fails(
      source.replaceFirst('values.length - 1', 'values.length'),
      'requires_failed',
    );
  });

  test('static siblings use lexical scope and establish every bound', () {
    String scope(String s) => 'class Board {\n$s\n}'
        .replaceFirst('void move<', 'static void move<')
        .replaceFirst('bool drag(', 'static bool drag(');
    final r = ok(scope(guard + move));
    expect(r.callProofs.single.callee, 'Board.move');
    expect(r.callProofs.single.caller, 'Board.drag');
    final bad = scope(guard.replaceFirst('i < 0 || ', '') + move);
    final issue = fails(bad, 'requires_failed').issues.single;
    expect(issue.message, contains('Board.move'));
    expect(issue.line, r.callProofs.single.line);
    // A class may use an unqualified top-level function. A local member
    // of the same name must prevent that fallback.
    expect(ok(scope(guard) + move).callProofs.single.callee, 'move');
    fails(
      scope('${guard}static void move(List<int> a, int i, int j) {}') + move,
      'unsupported',
    );
    fails(scope(guard + move).replaceAll('static ', ''), 'unsupported');
    fails(
      scope(
        guard.replaceFirst('move(cards, i, j)', 'move(cards, j, i)') + move,
      ),
      'unproved_exit',
    );
  });

  test('origin is relative to each call, through a prior edit and through two calls', () {
    const client = '''
/// @requires rows.length >= 2
/// @ensures permutation(rows)
/// @ensures originalIndex(rows[0]) == 0
/// @ensures rows[0] == old(rows)[0]
void bounce(List<int> rows) {
  move(rows, 0, 1);
  move(rows, 1, 0);
}
''';
    for (final body in [
      client,
      client.replaceFirst(
        'move(rows, 0, 1);',
        'rows.insert(1,rows.removeAt(0));',
      ),
    ]) {
      ok(move + body);
      fails(
        move + body.replaceFirst('rows[0]) == 0', 'rows[0]) == 1'),
        'unproved_exit',
      );
      fails(
        move + body.replaceFirst('old(rows)[0]', 'old(rows)[1]'),
        'unproved_exit',
      );
    }
  });

  test('old is rebound at each call and locals survive a mutation', () {
    const source = '''
/// @requires a.length >= 2
/// @ensures a.length == old(a).length - 1
/// @ensures a[0] == old(a)[1]
/// @ensures result == old(a[0])
int pop(List<int> a) {
  final n = a.removeAt(0);
  return n;
}
/// @requires xs.length >= 3
/// @ensures xs.length == old(xs).length - 2
/// @ensures result == old(xs)[1]
/// @ensures xs[0] == old(xs)[2]
int twice(List<int> xs) {
  final saved = xs[0];
  final n = pop(xs);
  if (n != saved) return 0;
  return pop(xs);
}
''';
    // The first summary gives only the new first cell. It must not
    // accidentally expose the implementation for any other cell.
    fails(source, 'unproved_exit');
    final sufficient = source.replaceFirst(
      'a[0] == old(a)[1]',
      'forall(0, a.length, (k) => a[k] == old(a)[k + 1])',
    );
    ok(sufficient);
    fails(
      sufficient.replaceFirst('xs.length >= 3', 'xs.length >= 2'),
      'requires_failed',
    );
    fails(
      sufficient.replaceFirst('result == old(xs)[1]', 'result == old(xs)[0]'),
      'unproved_exit',
    );
  });

  test('readonly callers can consume checked Boolean and scalar results transitively', () {
    const source = '''
/// @ensures result == (a.length > 0)
bool hasAny(List<int> a) {
  if (!nonempty(a)) return false;
  return true;
}
/// @ensures result == (a.length != 0)
bool nonempty(List<int> a) => count(a);
/// @ensures result == (xs.length > 0)
bool count(List<int> xs) {
  // @invariant i == 0
  for (var i = 0; i < xs.length; i++) {
    return true;
  }
  return false;
}
''';
    final r = ok(source);
    expect(r.callProofs.map((c) => c.callee), ['nonempty', 'count']);
    final broken = fails(
      source.replaceFirst('return true;\n  }', 'return false;\n  }'),
      'unproved_callee',
    );
    expect(broken.callProofs, isEmpty);
    expect(
      broken.issues.where((i) => i.code == 'unproved_callee'),
      hasLength(2),
    );
  });

  test('a loop accounts for calls on every back edge', () {
    const client = '''
/// @requires a.length >= 2 && n >= 0
/// @ensures permutation(a)
void repeat(List<int> a, int n) {
  // @invariant 0 <= i && i <= n
  for (var i = 0; i < n; i++) {
    move(a, 0, 1);
  }
}
''';
    final r = ok(move + client);
    expect(r.callProofs, hasLength(1));
    expect(r.loopProofs, hasLength(1));
    fails(move + client.replaceFirst('0, 1', 'i, 1'), 'requires_failed');
    fails(
      move +
          client.replaceFirst(
            'void repeat',
            '/// @ensures originalIndex(a[0]) == 0\nvoid repeat',
          ),
      'unproved_exit',
    );
  });

  test('checked callee cannot smuggle an edit through a read-only caller', () {
    fails(
      move +
          '''
/// @requires a.length >= 2
/// @ensures result == a[0]
int bad(List<int> a, List<int> b) {
  final saved = a[0];
  move(b, 0, 1);
  return saved;
}
'''
              .replaceFirst('a.length >= 2', 'b.length >= 2 && a.length >= 2'),
      'unsupported',
    );
  });

  test(
    'recursive cycles, unknown targets, aliases and shadowing fail closed',
    () {
      for (final (source, code) in [
        (guard, 'unsupported'),
        (
          guard +
              move.replaceFirst(
                'xs.insert(j, xs.removeAt(i));',
                'move(xs, i, j);',
              ),
          'recursive_call',
        ),
        (
          guard +
              move.replaceFirst(
                'xs.insert(j, xs.removeAt(i));',
                'drag(xs, i, j);',
              ),
          'recursive_call',
        ),
        (
          guard.replaceFirst('if (i != j)', 'final move = 1; if (i != j)') +
              move,
          'unsupported',
        ),
        (
          guard
                  .replaceFirst(
                    'if (i != j)',
                    'final alias = cards; if (i != j)',
                  )
                  .replaceFirst('move(cards', 'move(alias') +
              move,
          'unsupported',
        ),
        (
          guard.replaceFirst('move(cards', 'repo.move(cards') + move,
          'unsupported',
        ),
        (
          guard + move.replaceFirst('0 <= i && i < xs.length', 'i < i'),
          'unproved_callee',
        ),
        (
          guard +
              move
                  .replaceFirst('void move', 'Future<void> move')
                  .replaceFirst('j) {', 'j) async {'),
          'unproved_callee',
        ),
      ]) {
        expect(fails(source, code).callProofs, isEmpty);
      }
    },
  );
}
