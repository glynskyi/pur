import 'package:pur/pur.dart';
import 'package:test/test.dart';

import 'bucket_fixture.dart';

const nested = '''
class Row(final int units, final DateTime at);
class Charge(final int cents);
class Slot({required final int index, required final List<Charge> lines});

class Schedule() {
  /// @requires sales.every((e) => e.at.hour >= 0 && e.at.hour < 24)
  /// @ensures result.sum(lines.cents) == sales.sum(units)
  /// @ensures result[i].index == i
  List<Slot> run(List<Row> sales) {
    final slots = <Slot>[];
    for (var i = 0; i < 24; ++i) {
      final rows = sales.where((r) => r.at.hour == i).toList(growable:false);
      final charges = transform(rows);
      slots.add(Slot(lines: charges, index: i));
    }
    return slots;
  }
  /// @ensures result.sum(cents) == input.sum(units)
  List<Charge> transform(List<Row> input) =>
      input.map((row) => Charge(row.units)).toList();
}''';

void main() {
  test(
    'covers a full interval and reports a missed boundary on either side',
    () {
      expect(checkContracts(daily).issues, isEmpty);
      for (final (before, after, witness) in [
        ('d <= 31', 'd < 31', 31),
        ('d = 1', 'd = 2', 1),
      ]) {
        final issue = checkContracts(daily.replaceFirst(before, after))
            .issues
            .single;
        expect(issue.code, 'ensures_failed');
        expect(issue.message, contains('day=$witness'));
      }
      final impossible = checkContracts(
        daily.replaceFirst('1 <= r.day', '32 <= r.day'),
      );
      expect(impossible.issues.single.code, 'empty_domain');
    },
  );

  for (final (before, after) in [
    ('r.day <= 31', 'r.other <= 31'),
    ('1 <= r.day', '1 <= r.day || r.day == 0'),
    ('row.day == d', 'row.day <= d'),
    ('row.day == d', 'row.day == d + 1'),
    ('row.day == d', 'row.other == d'),
    ('result[i].day', 'result[2].day'),
    ('i + 1', 'i + 2'),
    ('Bucket(d, batch', 'Bucket(2, batch'),
    ('batch.fold', 'rows.fold'),
    ('n + item.cents', 'n - item.cents'),
    ('Bucket(d, batch', 'Bucket(rows.removeLast().day, batch'),
    ('Bucket(d, batch', 'Bucket(batch.length, batch'),
  ]) {
    test(
      'rejects $after',
      () => expect(
        checkContracts(daily.replaceFirst(before, after)).issues,
        isNotEmpty,
      ),
    );
  }

  test('composes the independent guarantee of the helper', () {
    expect(checkContracts(nested).issues, isEmpty);
    final missing = checkContracts(
      nested.replaceFirst(
        '/// @ensures result.sum(cents) == input.sum(units)',
        '',
      ),
    );
    expect(missing.issues.single.code, 'missing_contract');
    expect(
      checkContracts(nested.replaceFirst('Charge(row.units)', 'Charge(0)'))
          .issues
          .single
          .code,
      'ensures_failed',
    );
  });
  for (final (before, after) in [
    ('transform(rows)', 'transform(sales)'),
    ('lines: charges', 'lines: []'),
    ('index: i', 'index: i + 1'),
    ('sales.where', 'sales.skip(1).where'),
    ('r.at.hour', 'r.at.minute'),
    ('lines.cents', 'lines.unknown'),
    ('e.at.hour < 24', 'e.at.hour <= 24'),
    (
      '/// @ensures result.sum(cents)',
      '/// @requires false\n  /// @ensures result.sum(cents)',
    ),
  ]) {
    test(
      'refuses a broken transfer $after',
      () => expect(
        checkContracts(nested.replaceFirst(before, after)).issues,
        isNotEmpty,
      ),
    );
  }
}
