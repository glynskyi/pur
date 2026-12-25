import 'dart:io';
import 'dart:math';

import 'package:pur/pur.dart';
import 'package:test/test.dart';

import '../example/sorting.dart';
import 'sort_test.dart' show proves, rejects;

const shift = '''
/// @ensures sorted(xs, stable: true)
void place(List<int> xs) {
  final n = xs.length;
  for (var i = 1; i < n; i++) {
    final v = xs[i];
    var j = i - 1;
    while (j >= 0 && xs[j] > v) {
      xs[j + 1] = xs[j];
      j--;
    }
    xs[j + 1] = v;
  }
}
''';

const swaps = '''
/// @ensures sorted(xs, cmp, stable: true)
List<T> timeline<T>(List<T> xs, Comparator<T> cmp) {
  final a = xs.toList();
  var next = 0;
  while (next < a.length) {
    for (var hole = next; 0 < hole; hole -= 1) {
      final item = a[hole];
      final other = a[hole-1];
      if (cmp(item, other) >= 0) break;
      a[hole] = other;
      a[hole-1] = item;
    }
    next += 1;
  }
  return a;
}
''';

String sweep({
  String start = '0',
  String bound = 'k < n - p - 1',
  String left = 'k',
  String right = 'k+1',
  String step = 'k++',
  String compare = 'x.compareTo(y) > 0',
  bool stable = true,
}) =>
    '''
/// @ensures sorted(a, stable: $stable)
void custom(List<int> a) {
  final n = a.length;
  for (int p = 0; p < n - 1; ++p) {
    for (var k = $start; $bound; $step) {
      final x = a[$left];
      final y = a[$right];
      if ($compare) {
        a[$right] = x;
        a[$left] = y;
      }
    }
  }
}
''';

const select = '''
/// @ensures sorted(prices)
void cheapest(List<int> prices) {
  for (var first = 0; first < prices.length-1; first++) {
    var winner = first;
    for (var next = first+1; next < prices.length; next++) {
      if (prices[next] < prices[winner]) winner = next;
    }
    if (winner != first) {
      final old = prices[first];
      prices[first] = prices[winner];
      prices[winner] = old;
    }
  }
}
''';

void main() {
  test('return an in-place list, short circuit and copy with List.of', () {
    final same = shift
        .replaceFirst('void place', 'List<int> place')
        .replaceFirst('final n', 'if (xs.length < 2) return xs; final n')
        .replaceFirst('final v', 'var v')
        .trimRight();
    expect(
      proves(
        '${same.substring(0, same.length - 1)}return xs;}',
        'insertion',
      ).inPlace,
      isTrue,
    );
    rejects(
      shift.replaceFirst('final n', 'if (xs.length <= 2) return; final n'),
    );
    for (final copy in [
      'List.of(xs)',
      'List<T>.of(xs)',
      'List<T>.from(xs)',
      '[...xs]',
    ]) {
      expect(
        proves(swaps.replaceFirst('xs.toList()', copy), 'insertion').inPlace,
        isFalse,
      );
    }
    rejects(swaps.replaceFirst('xs.toList()', 'List<int>.from(xs)'));
  });
  test(
    'a delayed swap must use the minimum over the whole remaining range',
    () {
      proves(select, 'selection');
      proves(
        select
            .replaceFirst('if (winner != first)', '')
            .replaceFirst('prices.length-1', 'prices.length'),
        'selection',
      );
      rejects(
        select.replaceFirst('sorted(prices)', 'sorted(prices, stable: true)'),
        'stability_unproved',
      );
      rejects(
        select.replaceFirst('winner = next;', 'winner = first;'),
        'sort_index',
      );
      rejects(
        select.replaceFirst('winner = first;', 'winner = 0;'),
        'sort_coverage',
      );
      rejects(
        select.replaceFirst('< prices[winner]', '> prices[winner]'),
        'sort_order',
      );
      rejects(
        select.replaceFirst('= old;', '= prices[first];'),
        'sort_permutation',
      );
      rejects(
        select.replaceFirst('winner != first', 'winner == first'),
        'unsupported',
      );
      rejects(
        select.replaceFirst('next < prices.length', 'next < prices.length - 1'),
        'sort_coverage',
      );
    },
  );
  test('a scan may begin by comparing the pivot with itself', () {
    proves(select.replaceFirst('next = first+1', 'next = first'), 'selection');
    proves(
      select
          .replaceFirst('next = first+1', 'next = first')
          .replaceFirst('< prices[winner]', '<= prices[winner]'),
      'selection',
    );
    rejects(
      select.replaceFirst('next = first+1', 'next = first+2'),
      'sort_coverage',
    );
    // The same number of steps from the next item would leave the list.
    rejects(
      select.replaceFirst('next < prices.length', 'next <= prices.length'),
      'possible_overflow',
    );
    final exchange = sweep(
      start: 'p',
      bound: 'k<n',
      left: 'p',
      right: 'k',
      stable: false,
    );
    proves(exchange, 'exchange');
    proves(
      sweep(
        start: 'n-1-p',
        bound: 'k>=0',
        step: 'k--',
        left: 'k',
        right: 'n-1-p',
        stable: false,
      ),
      'exchangeReverse',
    );
    rejects(
      exchange.replaceFirst('stable: false', 'stable: true'),
      'stability_unproved',
    );
    rejects(
      exchange.replaceFirst('a[k] = x;', 'a[k] = y;'),
      'sort_permutation',
    );
    // Adjacent comparisons over the same range would read past the end.
    rejects(sweep(bound: 'k < n - p'), 'sort_index');
  });
  test('hole invariant holds with both cursor conventions and early exits', () {
    proves(shift, 'insertion');
    proves(
      shift.replaceFirst(
        'j >= 0 && xs[j] > v) {',
        'j >= 0) { if (v >= xs[j]) break;',
      ),
      'insertion',
    );
    proves(swaps, 'insertion');
    proves(
      swaps
          .replaceFirst(
            'if (cmp(item, other) >= 0) break;',
            'if (cmp(item, other) < 0) {',
          )
          .replaceFirst('= item;', '= item; }'),
      'insertion',
    );
  });

  test('infer an affine schedule independent of cursor offsets or names', () {
    proves(sweep(), 'bubble');
    proves(
      sweep(start: '1', bound: 'k <= n - p - 1', left: 'k-1', right: 'k'),
      'bubble',
    );
    proves(
      sweep(start: 'n-1', bound: 'k>p', step: '--k', left: 'k-1', right: 'k'),
      'bubbleReverse',
    );
    proves(sweep(bound: 'k < n-1'), 'bubble');
    proves(
      sweep(start: 'p+1', bound: 'k<n', left: 'p', right: 'k', stable: false),
      'exchange',
    );
    proves(
      sweep(
        start: 'n-2-p',
        bound: 'k>=0',
        step: 'k = k - 1',
        left: 'k',
        right: 'n-1-p',
        stable: false,
      ),
      'exchangeReverse',
    );
  });

  test('stability requires a strict local step and adjacent exchanges', () {
    rejects(shift.replaceFirst('> v', '>= v'), 'sort_stability');
    proves(
      shift
          .replaceFirst('> v', '>= v')
          .replaceFirst('stable: true', 'stable: false'),
      'insertion',
    );
    rejects(sweep(compare: 'y <= x'), 'sort_stability');
    rejects(
      sweep(start: 'p+1', bound: 'k<n', left: 'p', right: 'k'),
      'stability_unproved',
    );
    rejects(swaps.replaceFirst('>= 0', '> 0'), 'sort_stability');
  });

  test('a lost item can leave all the output keys in order', () {
    rejects(
      sweep().replaceFirst('a[k] = y;', 'a[k] = a[k+1];'),
      'sort_permutation',
    );
    rejects(shift.replaceFirst('= xs[j];', '= v;'), 'sort_permutation');
    rejects(
      shift.replaceFirst('final v = xs[i]', 'final v = xs[i-1]'),
      'sort_permutation',
    );
    rejects(
      shift.replaceFirst('xs[j + 1] = v;', 'xs[i] = v;'),
      'sort_permutation',
    );
    rejects(shift.replaceFirst('xs[j + 1] = v;', ''), 'unsupported');
    rejects(shift.replaceFirst('xs[j] > v', 'xs[j] > xs[j+1]'), 'unsupported');
  });

  test('index bounds, coverage, termination and order fail independently', () {
    rejects(shift.replaceFirst('i = 1', 'i = 2'), 'sort_coverage');
    rejects(sweep(bound: 'k < n - p - 2'), 'sort_coverage');
    rejects(sweep(bound: 'k < n'), 'sort_coverage');
    rejects(sweep(left: 'k-1'), 'sort_index');
    rejects(shift.replaceFirst('j--;', 'j++;'), 'sort_progress');
    rejects(shift.replaceFirst('j--;', 'j -= 0;'), 'sort_progress');
    rejects(swaps.replaceFirst('next += 1', 'next -= 1'), 'sort_progress');
    rejects(shift.replaceFirst('> v', '< v'), 'sort_order');
    rejects(
      swaps.replaceFirst('cmp(item, other)', 'cmp(other, item)'),
      'sort_order',
    );
    rejects(sweep(compare: 'x-y > 0'), 'unsupported');
    rejects(sweep(compare: 'x.compareTo(y) == 1'), 'unsupported');
    rejects(
      sweep().replaceFirst('n = a.length', 'n = a.length + 1 - 1'),
      'possible_overflow',
    );
  });

  test(
    'unsupported effects, aliases and unmodeled control flow fail closed',
    () {
      for (final (before, after) in [
        ('j--', 'xs.clear(); j--'),
        ('j--', 'j--; j--'),
        ('j--', 'continue; j--'),
        ('j--', 'return; j--'),
        ('i++', 'i += 2'),
        ('final v', 'late final v'),
        ('var j', 'late var j'),
        ('xs[j] > v', 'predicate(xs[j],v)'),
        ('j >= 0 && xs[j] > v', 'xs[j] > v && j >= 0'),
        ('final n', 'final xs = another; final n'),
        ('j--;', 'i--; j--;'),
        ('var j', 'final i = 0; var j'),
        ('= xs[j];', '= xs[j--];'),
      ]) {
        rejects(shift.replaceFirst(before, after));
      }
      rejects(swaps.replaceFirst('xs.toList()', 'xs'));
      rejects(swaps.replaceFirst('return a;', 'return xs;'));
      rejects(swaps.replaceFirst('cmp(item, other)', 'cmp(item, other) + 1'));
      rejects('''/// @ensures sorted(xs)
void noop(List<int> xs) {}''');
      rejects('''/// @ensures sorted(xs)
void bad(List<int> xs) { xs.clear(); }''');
    },
  );

  test('examples agree with the rank of each occurrence, including ties', () {
    final rng = Random(23);
    for (var n = 0; n <= 90; n++) {
      final tickets = [
        for (var i = 0; i < n; i++) Ticket(rng.nextInt(7) - 3, '#$i'),
      ];
      final original = [...tickets];
      final priorities = [for (final t in tickets) t.priority];
      final a = dispatch(tickets, (t) => t.priority);
      final b = ranked(tickets, (x, y) => y.priority.compareTo(x.priority));
      reorder(priorities);
      expect(tickets, orderedEquals(original));
      for (final (index, x) in tickets.indexed) {
        final rank = tickets.indexed
            .where(
              (e) =>
                  e.$2.priority > x.priority ||
                  e.$2.priority == x.priority && e.$1 < index,
            )
            .length;
        expect(a[rank], same(x));
        expect(b[rank], same(x));
        expect(priorities[n - 1 - rank], x.priority);
      }
    }
  });

  for (final solver in [PurSolver.z3, PurSolver.cvc5]) {
    test('${solver.name} discharges the same index obligations', () async {
      final v = await PurVerifier.start(solver: solver);
      addTearDown(v.close);
      for (final src in [sweep(), shift, swaps, select]) {
        final result = await v.check(src);
        expect(result.issues, isEmpty);
        expect(result.sortProofs, hasLength(1));
      }
      expect(v.queries, greaterThan(0));
      final bad = await v.check(sweep(bound: 'k < n-p-2'));
      expect(bad.issues.single.code, 'sort_coverage');
    }, skip: Platform.environment['SMTLIB_REQUIRE_SOLVERS'] != '1');
  }
}
