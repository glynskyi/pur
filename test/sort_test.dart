import 'package:pur/pur.dart';
import 'package:test/test.dart';

const indexed = r'''
/// @ensures sorted(cards, compare, stable: true)
List<T> rank<T>(List<T> cards, int Function(T, T) compare) {
  final pairs = [for (var k = 0; k < cards.length; k++) (k, cards[k])];
  pairs.sort((a,b) {
    final s = compare(a.$2, b.$2);
    return s != 0 ? s : a.$1.compareTo(b.$1);
  });
  return [for (final p in pairs) p.$2];
}
''';

const byKey = r'''
class Board {
  /// @ensures sorted(xs, by: rank, descending: true, stable: true)
  List<T> show<T>(List<T> xs, int Function(T) rank) {
    final pairs = xs.indexed.toList();
    pairs.sort((x, y) {
      final result = rank(y.$2).compareTo(rank(x.$2));
      if (result != 0) return result;
      return x.$1.compareTo(y.$1);
    });
    return pairs.map((p) => p.$2).toList();
  }
}
''';

SortProof proves(String source, String rule) {
  final r = checkContracts(source);
  expect(r.issues, isEmpty, reason: source);
  expect(r.clauses, 1);
  final proof = r.sortProofs.single;
  expect(proof.rule, rule);
  return proof;
}

void rejects(String source, [String? code]) {
  final report = checkContracts(source);
  expect(report.sortProofs, isEmpty, reason: source);
  final issue = report.issues.single;
  if (code != null) expect(issue.code, code, reason: issue.toString());
}

const fieldSort = '''
/// @ensures sorted(cards, by: (c) => c.rank, stable: true)
void move(List<Card> cards) {
  for (int i=1;i<cards.length;i++) {
    final x = cards[i];
    var k = i;
    while (k>0 && cards[k-1].rank > x.rank) {
      cards[k] = cards[k-1];
      k--;
    }
    cards[k] = x;
  }
}
''';

void main() {
  test('use the declared final int projection in both operands', () {
    const model = 'class const Card(final int rank, final int size);';
    const src = '$model\n$fieldSort';
    proves(src, 'insertion');
    rejects(src.replaceFirst('x.rank', 'x.size'), 'unsupported');
    rejects(
      src.replaceFirst('final int rank', 'final double rank'),
      'unsupported',
    );
    rejects(
      src.replaceFirst('(c) => c.rank', '(c) => other.rank'),
      'invalid_contract',
    );
    rejects(src.replaceFirst('x.rank', 'x.rank + 1'), 'unsupported');
    rejects(src.replaceFirst('c.rank', 'c.size'), 'unsupported');
    const remote = "import 'cards.dart';\n$fieldSort";
    expect(
      checkContracts(
        remote,
        imports: {'cards.dart': model},
      ).sortProofs.single.stable,
      isTrue,
    );
    rejects(remote, 'unsupported');
    final changed = checkContracts(
      remote,
      imports: {'cards.dart': 'class Card { int rank=0; }'},
    );
    expect(changed.issues.single.code, 'unsupported');
  });

  test(
    'lexicographic index ordering makes distinct occurrences unambiguous',
    () {
      final p = proves(indexed, 'indexed');
      expect(p.stable && !p.descending && !p.inPlace && p.usesSdkSort, isTrue);
      final method = proves(byKey, 'indexed');
      expect(method.descending, isTrue);
      expect(method.declaration, 'Board.show');
    },
  );

  test(
    'reversed, missing and overriding tie breakers have different failures',
    () {
      rejects(
        indexed.replaceFirst(r'a.$1.compareTo(b.$1)', r'b.$1.compareTo(a.$1)'),
        'stability_unproved',
      );
      rejects(
        indexed.replaceFirst(r'a.$1.compareTo(b.$1)', '0'),
        'stability_unproved',
      );
      rejects(indexed.replaceFirst('s != 0', 's == 0'), 'sort_order');
      rejects(byKey.replaceFirst(r'rank(y.$2)', r'rank(x.$2)'), 'sort_order');
    },
  );

  test(
    'reject truncation, duplication, side effects, aliasing and shadowing',
    () {
      for (final (before, after) in [
        ('k = 0', 'k = 1'),
        ('k++', 'k--'),
        ('k <', 'k <='),
        ('cards[k]', 'cards[0]'),
        ('(k, cards', '(0, cards'),
        ('in pairs)', 'in pairs.reversed)'),
        (r'p.$2', r'pairs.first.$2'),
        ('pairs.sort', 'cards.clear(); pairs.sort'),
        ('final s =', 'late final s ='),
        ('final s =', 'cards.clear(); final s ='),
        ('(a,b)', '(compare,b)'),
        ('s != 0', 's == 1'),
        ('return s', 'return evil(s)'),
      ]) {
        rejects(indexed.replaceFirst(before, after));
      }
    },
  );

  test('ordinary SDK sort has no stable tie guarantee', () {
    const source = '''/// @ensures sorted(xs)
void order(List<int> xs) => xs.sort();''';
    expect(proves(source, 'listSort').inPlace, isTrue);
    rejects(
      source.replaceFirst('sorted(xs)', 'sorted(xs, stable: true)'),
      'stability_unproved',
    );
    proves('''/// @ensures sorted(xs, descending: true)
List<int> reversed(List<int> xs) => [...xs]..sort((x,y) => y.compareTo(x));
''', 'listSort');
    proves('''/// @ensures sorted(xs, cmp)
void reorder<T>(List<T> xs, Comparator<T> cmp) { xs.sort(cmp); }
''', 'listSort');
  });

  test('validate the full contract and callback signature', () {
    for (final (before, after) in [
      ('sorted(cards', 'sorted(other'),
      ('stable: true', 'stable: x'),
      ('stable: true', 'stable: true, stable: true'),
      ('stable: true', 'stable: true, by: compare'),
      ('stable: true', 'stabel: true'),
      ('int Function(T, T)', 'int Function(T)'),
      ('int Function(T, T)', 'dynamic'),
      ('stable: true)', 'stable: true) || true'),
    ]) {
      rejects(indexed.replaceFirst(before, after), 'invalid_contract');
    }
  });
}
