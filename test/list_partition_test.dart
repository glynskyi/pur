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
