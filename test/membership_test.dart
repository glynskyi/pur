import 'package:pur/pur.dart';
import 'package:test/test.dart';

const put = 'await db.save(key, (batch) => batch.contains(item))';
ContractReport check(String body, [String rule = put]) => checkContracts('''
/// @sequence $rule
Future<void> update(Key key, Item item, List<Item> old) async { $body }
''');

void main() {
  test('an empty cache defeats replacement by map', () {
    final result = check('''
      final rows = old.map((it) => it.id == item.id ? item : it).toList(growable:false);
      await db.save(key, rows);
    ''');
    expect(result.issues.single.code, 'argument_mismatch');
    expect(result.issues.single.message, contains('old is empty'));
    expect(result.issues.single.line, 2);
  });
  test('an unconditional element works before or after a spread', () {
    for (final list in [
      '[item]',
      '[...old.where((it) => it.id != item.id), item]',
      '<Item>[item, ...old]',
      '[for (final it in old) if (it.id != item.id) it, item]',
    ]) {
      expect(check('await db.save(key, $list);').issues, isEmpty);
      expect(
        check('final list = $list; await db.save(key, list);').issues,
        isEmpty,
      );
    }
  });
  test('matches a captured value by declaration, including named arguments', () {
    const rule =
        'fresh = await api.lookup(key) -> await db.put(items: (xs) => xs.contains(fresh))';
    const load = 'final result = await api.lookup(key);';
    expect(
      check(
        '$load final alias = result; await db.put(items: [alias]);',
        rule,
      ).issues,
      isEmpty,
    );
    expect(
      check(
        '$load final fresh = item; await db.put(items: [fresh]);',
        rule,
      ).issues.single.code,
      'argument_mismatch',
    );
  });
  for (final invalid in [
    'await db.save(key, []);',
    'await db.save(key, [...old]);',
    'await db.save(key, [if (ready) item]);',
    'await db.save(key, [for (final it in old) item]);',
    'await db.save(key, [oldItem]);',
    'if (ok) { final item = old.first; await db.save(key, [item]); } else { await db.save(key,[item]); }',
    'if (ok) await db.save(key, [item]);',
    'final rows = [item]; rows.clear(); await db.save(key, rows);',
    'final rows = [item]; await db.save(key, rows..clear());',
    'final rows = [item]; await db.save(rows.clear(), rows);',
    'final rows = [item]; await db.save(key, rows); await db.save(key, rows);',
    'late final rows = [item]; await db.save(key, rows);',
    'var rows = [item]; await db.save(key, rows);',
    'await db.save(key, makeRows(item));',
    'db.save(key, [item]);',
  ]) {
    test('rejects $invalid', () => expect(check(invalid).passed, isFalse));
  }
  for (final invalid in [
    '(xs) => xs.contains(_)',
    '(xs) => xs.contains(xs)',
    '(xs) => ys.contains(item)',
    '(xs) => xs.contains(item.id)',
    '(xs) async => xs.contains(item)',
    '(xs) => xs.any(item)',
    '(xs) => true',
    '(xs) => xs.contains(item) || true',
  ]) {
    test('rejects predicate $invalid', () {
      expect(
        check('', 'await db.save(key, $invalid)').issues.single.code,
        'invalid_contract',
      );
    });
  }
}
