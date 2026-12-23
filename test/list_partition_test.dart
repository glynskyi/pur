import 'package:pur/pur.dart';
import 'package:test/test.dart';

const family = '''
sealed class Entry(final int units);
class Order(super.units) extends Entry;
class Bonus(super.units) extends Entry;
enum Kind { sale, award }
class Bucket(final Kind kind, final int total);
''';
const partition = '''
/// @ensures result.sum(total) == rows.sum(units)
List<Bucket> summarize(List<Entry> rows) {
  return Kind.values.reversed.mapNotNull((key) {
    final part = switch(key) {
      .sale => rows.whereType<Order>(),
      Kind.award => rows.whereType<Bonus>(),
    };
    return part.isEmpty ? null : Bucket(key, part.sumBy((item) => item.units));
  });
}''';

void main() {
  const sale = '/// @ensures case Order() => Bucket(kind: .sale)\n';
  const award = '/// @ensures case Bonus() => Bucket(kind: Kind.award)\n';
  const labeled = '$family$sale$award$partition';

  test('a permutation preserves the grand total but fails the label rule', () {
    String swap(String s) => s
        .replaceFirst('whereType<Order>', 'whereType<Temp>')
        .replaceFirst('whereType<Bonus>', 'whereType<Order>')
        .replaceFirst('whereType<Temp>', 'whereType<Bonus>');
    expect(checkContracts(swap(family + partition)).issues, isEmpty);
    expect(checkContracts(labeled).issues, isEmpty);
    final swapped = swap(labeled);
    final issue = checkContracts(swapped).issues.single;
    expect(issue.code, 'mapping_failed');
    expect(
      issue.message,
      contains('expected Order under Kind.sale, found it under Kind.award'),
    );
    expect(swapped.split('\n')[issue.line - 1], contains('Kind.award =>'));
  });

  test('checks that the summary stores the selected enum value', () {
    for (final value in ['Kind.sale', '.award', 'translate(key)']) {
      final source = labeled.replaceFirst('Bucket(key,', 'Bucket($value,');
      expect(checkContracts(source).issues.single.code, 'mapping_failed');
    }
  });

  test('follows a named field through an imported constructor in either clause order', () {
    final models = family.replaceFirst(
      'final Kind kind, final int total',
      '{required final Kind kind, required final int total}',
    );
    final body = partition
        .replaceFirst('List<Bucket>', '$sale${award}List<Bucket>')
        .replaceFirst('Bucket(key, part.', 'Bucket(kind: key, total: part.');
    final report = checkContracts(
      "import 'model.dart';\n$body",
      imports: {'model.dart': models},
    );
    expect(report.issues, isEmpty);
    expect(report.clauses, 3);
  });

  test('distinguishes two constructor arguments of the same type', () {
    final source = labeled
        .replaceFirst('final Kind kind,', 'final Kind kind, final Kind other,')
        .replaceFirst('Bucket(key,', 'Bucket(key, .sale,');
    expect(checkContracts(source).issues, isEmpty);
    final swapped = source.replaceFirst(
      'final Kind kind, final Kind other',
      'final Kind other, final Kind kind',
    );
    expect(checkContracts(swapped).issues.single.code, 'mapping_failed');
  });

  test('refuses a label without evidence of a complete partition', () {
    final noSum = labeled.replaceFirst(
      '/// @ensures result.sum(total) == rows.sum(units)',
      '',
    );
    expect(checkContracts(noSum).issues.single.code, 'missing_contract');
    final badSum = labeled.replaceFirst('item.units', '1');
    expect(checkContracts(badSum).issues.single.code, 'ensures_failed');
  });

  for (final (old, value) in [
    ('case Order()', 'case Unknown()'),
    ('Bucket(kind: .sale)', 'Bucket(kind: .other)'),
    ('Bucket(kind: .sale)', 'Bucket(kind: Other.sale)'),
    ('Bucket(kind: .sale)', 'Bucket(kind: .sale, total: 0)'),
    ('Bucket(kind: .sale)', 'Bucket(.sale)'),
    ('Bucket(kind: .sale)', 'Other(kind: .sale)'),
    ('Bucket(kind: .sale)', 'Bucket(total: .sale)'),
    ('Bucket(kind: .sale)', 'Bucket(typo: .sale)'),
    ('Bucket(kind: .sale)', 'Bucket(kind: .sale); other()'),
  ]) {
    test('rejects invalid group contract $value', () {
      expect(
        checkContracts(labeled.replaceFirst(old, value)).issues,
        isNotEmpty,
      );
    });
  }

  test('each declared variant contributes once in either enum order', () {
    expect(checkContracts(family + partition).issues, isEmpty);
    expect(
      checkContracts(family + partition.replaceFirst('.reversed', '')).issues,
      isEmpty,
    );
    final dense = partition
        .replaceFirst('mapNotNull', 'map')
        .replaceFirst('part.isEmpty ? null : ', '')
        .replaceFirst(
          'part.sumBy((item) => item.units)',
          'part.fold<int>(0,(n,e) => n + e.units)',
        )
        .replaceFirst('});', '}).toList();');
    expect(checkContracts(family + dense).issues, isEmpty);
    expect(checkContracts(family + sale + award + dense).issues, isEmpty);
  });

  test('reports both dropped and double counted variants', () {
    final report = checkContracts(
      family + partition.replaceFirst('<Bonus>', '<Order>'),
    );
    final issue = report.issues.single;
    expect(issue.code, 'ensures_failed');
    expect(issue.message, allOf(contains('Order × 2'), contains('Bonus × 0')));
  });

  test(
    'adding a variant in a model import invalidates the previously valid rule',
    () {
      ContractReport check(String types) => checkContracts(
        "import 'types.dart';\n$partition",
        imports: {'types.dart': types},
      );
      expect(check(family).issues, isEmpty);
      final issue = check('$family class Credit(super.units) extends Entry;')
          .issues
          .single;
      expect(issue.message, contains('Credit × 0'));
    },
  );

  for (final (old, change) in [
    ('sealed class', 'abstract class'),
    ('extends Entry;', 'extends Entry implements Bonus;'),
    ('Kind.values.reversed', 'Kind.values.skip(1)'),
    ('switch(key)', 'switch(other)'),
    ('.sale =>', '.sale when flag =>'),
    ('Kind.award =>', '_ =>'),
    ('rows.whereType<Order>()', 'rows.whereType<Order>().take(1)'),
    ('rows.whereType<Bonus>()', 'other.whereType<Bonus>()'),
    ('rows.whereType<Bonus>()', 'rows.whereType<Entry>()'),
    ('part.isEmpty', 'part.length <= 1'),
    ('part.isEmpty', 'rows.isEmpty'),
    ('item.units', 'item.units + 1'),
    ('part.sumBy', 'rows.sumBy'),
  ]) {
    test(
      'refuses $change',
      () => expect(
        checkContracts((family + partition).replaceFirst(old, change)).issues,
        isNotEmpty,
      ),
    );
  }
}
