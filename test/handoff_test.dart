import 'package:pur/pur.dart';
import 'package:test/test.dart';

ContractReport check(String contract, String body) => checkContracts('''
/// @sequence $contract
Future<View> build() async { $body }
''');

void main() {
  const convert =
      'rows = response.week.map(Decoder.from).toList(growable: false)\n'
      '/// -> grouped = collect(rows)\n'
      '/// -> return View(history: [...today, ...grouped])';
  const pipeline = '''
    final result = response.week.map(Decoder.from).toList(growable: false);
    final items = collect(result);
    final alias = items;
    return View(history: [...today, ...alias]);
  ''';
  test('tracks decoded data through a returned ordered list', () {
    expect(check(convert, pipeline).issues, isEmpty);
    final wrapped = convert.replaceFirst(
      'View(history: [...today, ',
      'View(\n/// history: [\n/// ...today,\n/// ',
    );
    expect(check(wrapped, pipeline).issues, isEmpty);
  });
  for (final (before, after, code) in [
    ('response.week', 'response.month', 'sequence_failed'),
    ('Decoder.from', 'Decoder.old', 'sequence_failed'),
    ('growable: false', 'growable: true', 'argument_mismatch'),
    ('collect(result)', 'collect(other)', 'argument_mismatch'),
    ('...today, ...alias', '...alias, ...today', 'argument_mismatch'),
    ('...alias', '...alias, ...alias', 'argument_mismatch'),
    ('...alias', '...?alias', 'argument_mismatch'),
    ('...alias', 'if (ok) ...alias', 'argument_mismatch'),
    ('...alias', 'items', 'argument_mismatch'),
    ('...alias', '...stale', 'argument_mismatch'),
    ('return View', 'final discarded = View', 'sequence_failed'),
  ]) {
    test('rejects $after in the pipeline', () {
      expect(
        check(convert, pipeline.replaceFirst(before, after)).issues.single.code,
        code,
      );
    });
  }
  test('requires the actual return and accepts arrow bodies', () {
    expect(
      check('return View(x)', 'View(x); return stale;').issues.single.code,
      'sequence_failed',
    );
    expect(
      checkContracts('/// @sequence return View(x)\nView f() => View(x);')
          .issues,
      isEmpty,
    );
    expect(
      check('return await api.read()', 'return await api.read();').issues,
      isEmpty,
    );
    expect(
      check('return await api.read()', 'return api.read();').issues.single.code,
      'sequence_failed',
    );
  });
  const sequence =
      'try feed = await repo.fetch() -> emit(View(_ + feed.history))';
  const body = '''
    if (showLoading) { final loading = await start(); emit(loading); }
    try {
      final result = await repo.fetch();
      if (available) { emit(View(result.current + result.history)); }
      else { emit(View(fallback + result.history)); }
    } catch (e) { emit(Error(e)); }
  ''';
  test('checks both success paths after optional loading', () {
    expect(check(sequence, body).issues, isEmpty);
    for (final replacement in [
      'fallback',
      'result.history + fallback',
      'fallback + cached.history',
    ]) {
      expect(
        check(
          sequence,
          body.replaceFirst('fallback + result.history', replacement),
        ).issues.single.code,
        'argument_mismatch',
      );
    }
    expect(
      check(
        sequence,
        body.replaceFirst('emit(loading);', 'return;'),
      ).issues.single.code,
      'unsupported',
    );
  });
  for (final malformed in [
    'return x',
    'return x = load()',
    'return View(x) -> emit(x)',
    'x = read() -> yield x -> return View(x)',
    'return View([...?rows])',
    'return View([if (ok) ...rows])',
    'return View([rows])',
    'data?.map(convert).toList()',
    'data.map(_).toList()',
  ]) {
    test('does not silently accept $malformed', () {
      expect(check(malformed, pipeline).issues.single.code, 'invalid_contract');
    });
  }
}
