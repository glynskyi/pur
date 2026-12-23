import 'package:pur/pur.dart';
import 'package:test/test.dart';

const models = '''
class Row(final int cents, final int tax);
class Line(final int code, final int total);
''';
const rule = '/// @ensures result.sum(total) == rows.sum(cents)';
const mapping = 'rows.map((row) => Line(0, row.cents)).toList()';
const groups = 'rows.sortedBy((e) => e.tax).groupBy((e) => e.tax)';
const sum = 'batch.sumBy((item) => item.cents)';
const source =
    '''import 'models.dart';
$rule
List<Line> lines(List<Row> rows) => $mapping;''';

void main() {
  ContractReport check(String expression, {String types = models}) =>
      checkContracts(
        '$types\n$rule\nList<Line> lines(List<Row> rows) => $expression;',
      );
  test('tracks named, positional, inherited and classic constructor arguments', () {
    expect(check(mapping).issues, isEmpty);
    expect(
      check(mapping.replaceFirst('0, row.cents', 'row.cents, 0'))
          .issues
          .single
          .code,
      'ensures_failed',
    );
    expect(
      check(
        mapping,
        types: models.replaceFirst(
          'class Line(final int code, final int total);',
          'class Line { final int code; final int total; Line(this.code, this.total); }',
        ),
      ).issues,
      isEmpty,
    );
    expect(
      check(
        'rows.map((n) => Line(total: n.cents, code: 4)).toList(growable:false)',
        types: models.replaceFirst(
          'Line(final int code, final int total)',
          'Line({required final int code, required final int total})',
        ),
      ).issues,
      isEmpty,
    );
    expect(
      check(
        mapping,
        types: models.replaceFirst(
          'class Line(final int code, final int total);',
          'sealed class Base(final int total); class Line(final int code, super.total) extends Base;',
        ),
      ).issues,
      isEmpty,
    );
  });

  test(
    'a direct import participates in verification without executing code',
    () async {
      expect(checkContracts(source).issues.single.code, 'unsupported');
      final verifier = await PurVerifier.start();
      addTearDown(verifier.close);
      expect(
        (await verifier.check(source, imports: {'models.dart': models})).issues,
        isEmpty,
      );
      expect(
        checkContracts(
          source,
          imports: {'other.dart': models},
        ).issues.single.code,
        'unsupported',
      );
      expect(
        checkContracts(
          source,
          imports: {
            'models.dart': models.replaceFirst(
              'int code, final int total',
              'int total, final int code',
            ),
          },
        ).issues.single.code,
        'ensures_failed',
      );
    },
  );

  for (final total in [
    sum,
    'batch.sumOf((e) => e.cents)',
    'batch.fold<int>(0,(n,e) => n + e.cents)',
  ]) {
    test('conserves the grouped amount using $total', () {
      expect(
        check('$groups.mapToList((key, batch)=>Line(key, $total))').issues,
        isEmpty,
      );
    });
  }
  for (final total in [
    'batch.length',
    '0',
    'batch.sumBy((e) => e.tax)',
    'batch.sumBy((e) => e.cents * 2)',
    'rows.sumBy((e) => e.cents)',
    'batch.fold<int>(1,(n,e)=>n+e.cents)',
    'batch.fold<int>(0,(n,e)=>n-e.cents)',
  ]) {
    test('rejects a changed contribution $total', () {
      expect(
        check('$groups.mapToList((key, batch)=>Line(key, $total))')
            .issues
            .single
            .code,
        'ensures_failed',
      );
    });
  }
  test(
    'refuses to infer totals across extra filters, callbacks or mutable fields',
    () {
      for (final altered in [
        mapping.replaceFirst('rows.', 'rows.where((r) => r.tax > 0).'),
        mapping.replaceFirst(
          '=> Line(0, row.cents)',
          '{ clear(); return Line(0,row.cents); }',
        ),
        mapping.replaceFirst('Line(0, row.cents)', 'unknown(row.cents)'),
      ]) {
        expect(check(altered).issues.single.code, 'unsupported');
      }
      expect(
        check(
          mapping,
          types: models.replaceFirst('final int cents', 'var int cents'),
        ).issues.single.code,
        'unsupported',
      );
    },
  );
  test('length follows a full map but not a filtered input', () {
    final code = source.replaceFirst(
      rule,
      '/// @ensures result.length == rows.length',
    );
    expect(
      checkContracts(code, imports: {'models.dart': models}).issues,
      isEmpty,
    );
    expect(
      checkContracts(
        code.replaceFirst('rows.map', 'rows.skip(1).map'),
        imports: {'models.dart': models},
      ).issues.single.code,
      'unsupported',
    );
  });
  test('prohibits extra uses of lists in arguments and selectors', () {
    for (final body in [
      mapping.replaceFirst('Line(0,', 'Line(rows.removeLast().tax,'),
      '$groups.mapToList((key, batch)=>Line(batch.removeLast().tax, $sum))',
      '$groups.mapToList((key, batch)=>Line(clear(rows), $sum))',
    ]) {
      expect(check(body).issues.single.code, 'unsupported');
    }
  });
}
