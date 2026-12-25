import 'dart:math';

import 'package:pur/src/invariants/certificate.dart';
import 'package:pur/src/invariants/search.dart';
import 'package:test/test.dart';

typedef _Row = (List<int> factors, int limit);

bool _holds(_Row row, List<int> point) {
  var sum = 0;
  for (var i = 0; i < point.length; i++) {
    sum += row.$1[i] * point[i];
  }
  return sum <= row.$2;
}

Iterable<List<int>> _grid(int size, int radius) sync* {
  final total = pow(2 * radius + 1, size) as int;
  for (var n = 0; n < total; n++) {
    var rest = n;
    yield [
      for (var i = 0; i < size; i++)
        () {
          final digit = rest % (2 * radius + 1);
          rest ~/= 2 * radius + 1;
          return digit - radius;
        }(),
    ];
  }
}

int _literal(Search search, List<int> unknowns, _Row row) => search.atMost({
  for (var i = 0; i < unknowns.length; i++)
    if (row.$1[i] != 0) unknowns[i]: BigInt.from(row.$1[i]),
}, BigInt.from(row.$2));

void main() {
  test(
    'malformed arithmetic certificates and invalid references fail closed',
    () {
      final atoms = [
        Bound({0: BigInt.one}, BigInt.zero),
        Bound({0: BigInt.one}, BigInt.one),
      ];
      final valid = Lemma([1, 2], [BigInt.one, BigInt.one]);
      bool replay(Step lemma) => certify([
        const Given([0]),
        const Given([3]),
        lemma,
        const Derived([], [0, 1, 2]),
      ], atoms);
      expect(replay(valid), isTrue);
      expect(replay(Lemma([1, 2], [BigInt.one, BigInt.two])), isFalse);
      expect(replay(Lemma([1, 2], [BigInt.one, -BigInt.one])), isFalse);
      expect(replay(const Derived([], [0, 2])), isFalse);
      expect(replay(const Derived([], [-1])), isFalse);
      expect(replay(const Given([-1])), isFalse);
      expect(replay(const Given([4])), isFalse);
      expect(replay(const Derived([], [0, 1])), isFalse);
    },
  );

  test('agrees with enumeration and certifies every refutation', () {
    final random = Random(17);
    var refuted = 0, satisfied = 0;
    for (var round = 0; round < 1200; round++) {
      final size = 2 + random.nextInt(3);
      final radius = 2;
      _Row row() {
        final factors = [
          for (var i = 0; i < size; i++)
            random.nextInt(3) == 0 ? 0 : random.nextInt(7) - 3,
        ];
        if (factors.every((n) => n == 0)) factors[random.nextInt(size)] = 1;
        return (factors, random.nextInt(9) - 4);
      }

      final clauses = [
        for (var i = 0; i < 3 + random.nextInt(14); i++)
          [
            for (var k = 0; k <= random.nextInt(3); k++)
              (row(), random.nextBool()),
          ],
      ];
      final search = Search();
      final unknowns = [for (var i = 0; i < size; i++) search.unknown()];
      for (final x in unknowns) {
        search
          ..add([
            search.atMost({x: BigInt.one}, BigInt.from(radius)),
          ])
          ..add([
            search.atMost({x: -BigInt.one}, BigInt.from(radius)),
          ]);
      }
      final alive = _grid(size, radius).toList();
      // Clauses arrive in two portions. The search must stay usable.
      for (final part in [clauses.take(5), clauses.skip(5)]) {
        for (final clause in part) {
          search.add([
            for (final (row, positive) in clause)
              _literal(search, unknowns, row) ^ (positive ? 0 : 1),
          ]);
          alive.removeWhere((p) => !clause.any((l) => _holds(l.$1, p) == l.$2));
        }
        final result = search.solve();
        expect(result, alive.isNotEmpty, reason: 'round $round');
        if (result) {
          final point = [for (final x in unknowns) search.value(x).toInt()];
          expect(alive.any((p) => '$p' == '$point'), isTrue);
          satisfied++;
        } else {
          expect(certify(search.steps, search.atoms), isTrue);
          refuted++;
          break;
        }
      }
    }
    expect(refuted, greaterThan(200));
    expect(satisfied, greaterThan(200));
  });
}
