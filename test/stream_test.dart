import 'package:pur/pur.dart';
import 'package:test/test.dart';

void main() {
  const flow =
      'cached = await db.read(id) -> yield cached -> fresh = await api.fetch(id) -> await db.put(id, fresh) -> yield fresh';
  const start =
      'final old = await db.read(id); yield old; final latest = await api.fetch(id);';
  const save = 'await db.put(id, latest);';
  ContractReport verify(
    String body, {
    String steps = flow,
    String mode = 'async*',
  }) => checkContracts('''
/// @sequence $steps
Stream<int> load(int id) $mode { $body }
''');
  test('tracks each yield of an async generator with full consumption', () {
    expect(
      verify('$start $save final alias = latest; yield alias;').issues,
      isEmpty,
    );
  });
  for (final (body, code) in [
    ('$start $save yield old;', 'argument_mismatch'),
    ('$start $save yield id;', 'argument_mismatch'),
    ('$start await db.put(id, old); yield latest;', 'argument_mismatch'),
    ('$start yield latest; $save', 'sequence_failed'),
    ('$start $save if (id > 0) return; yield latest;', 'sequence_failed'),
    ('$start $save if (id > 0) yield latest;', 'sequence_failed'),
    ('$start $save yield latest; yield latest;', 'sequence_failed'),
    ('$start $save yield* other;', 'unsupported'),
    ('$start $save yield await api.fetch(id);', 'unsupported'),
  ]) {
    test('rejects $body', () => expect(verify(body).issues.single.code, code));
  }
  test('rejects unbound yields or ambiguous scopes', () {
    expect(
      verify('yield id;', steps: 'yield id').issues.single.code,
      'invalid_contract',
    );
    expect(
      verify('db.read(id);', steps: 'db.read').issues.single.code,
      'unsupported',
    );
    expect(verify('', mode: 'async').issues.single.code, 'unsupported');
    expect(verify('', mode: 'sync*').issues.single.code, 'unsupported');
    expect(verify('', steps: 'try $flow').issues.single.code, 'unsupported');
  });
}
