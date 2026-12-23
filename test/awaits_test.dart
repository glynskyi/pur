import 'package:pur/pur.dart';
import 'package:test/test.dart';

void main() {
  ContractReport check(String body, [String calls = 'db.save']) =>
      checkContracts('/// @awaits $calls\nFuture<void> run() async { $body }');

  test('checks conditional steps and failure cleanup independently', () {
    final report = check('''
try {
  if (online) await (db.save());
  await db.save();
} catch (e) {
  await rollback();
  rethrow;
}''', 'db.save, rollback');
    expect(report.clauses, 1);
    expect(report.issues, isEmpty);
  });

  for (final body in [
    'if (online) await db.save(); else db.save();',
    'try { await db.save(); } catch (_) { db.save(); }',
    'return db.save();',
    'unawaited(db.save());',
    'await Future.wait([db.save()]);',
    'queue(() async { await db.save(); });',
    'await db?.save();',
    'await other.save();',
  ]) {
    test('rejects $body', () {
      expect(check(body).issues.single.code, 'awaits_failed');
    });
  }

  test('rejects invalid arguments', () {
    expect(
      check('await db.save();', 'db.save()').issues.single.code,
      'invalid_contract',
    );
  });

  test('allows an eager Success wrapper and a shorthand failure factory', () {
    const source = '''
/// @on Offline from api.fetch -> return .failure
Future<Result> fetch() async {
  try {
    return Success(await api.fetch());
  } on Offline catch (error) {
    return .failure(error);
  }
}
''';
    expect(checkContracts(source).issues, isEmpty);
    expect(checkContracts(source.replaceFirst('await ', '')).passed, isFalse);
    expect(
      checkContracts(source.replaceFirst('Success(', 'cache?.save(')).passed,
      isFalse,
    );
  });
}
