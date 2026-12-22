import 'dart:math';

import 'package:code_contracts/src/linear.dart';
import 'package:test/test.dart';

void main() {
  test('solver agrees with exhaustive search on small integer systems', () {
    final random = Random(905);
    BigInt number() => BigInt.from(random.nextInt(11) - 5);
    final x = Linear.variable('x'), y = Linear.variable('y');
    final limit = Linear.number(BigInt.from(4));
    var decided = 0;
    for (var i = 0; i < 1000; i++) {
      final rows = [
        x - limit,
        -x - limit,
        y - limit,
        -y - limit,
        for (var j = 0; j < 4; j++)
          x.scaled(number()) + y.scaled(number()) + Linear.number(number()),
      ];
      bool satisfies(Map<String, BigInt> m) =>
          rows.every((r) => r.evaluate(m) <= BigInt.zero);
      try {
        final model = solve(rows);
        if (model != null) {
          expect(satisfies(model), isTrue);
        } else {
          for (var a = -4; a <= 4; a++) {
            for (var b = -4; b <= 4; b++) {
              expect(
                satisfies({'x': BigInt.from(a), 'y': BigInt.from(b)}),
                isFalse,
              );
            }
          }
        }
        decided++;
      } on Inconclusive {
        // A fractional projection must never count as proof.
      }
    }
    expect(decided, greaterThan(900));
  });
}
