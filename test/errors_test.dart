import 'package:code_contracts/code_contracts.dart';
import 'package:test/test.dart';

void main() {
  ContractReport check(
    String handler, {
    String expected = 'return Failure',
    String request = 'final data = await api.get(); return Ok(data);',
    String type = 'on Offline catch (e)',
    String suffix = '',
  }) => checkContracts('''
/// @contract on Offline from api.get -> $expected
Future<Result> load() async {
  try {
    $request
  } $type {
    $handler
  } $suffix
}
''');

  test('typed exceptions can be turned into failure values', () {
    for (final handler in [
      'return Failure(e);',
      'return const Failure<int>();',
      'if (retry) return Failure.retry(e); return Failure.retry(e);',
    ]) {
      final r = check(
        handler,
        expected: handler.startsWith('if')
            ? 'return Failure.retry'
            : 'return Failure',
      );
      expect(r.clauses, 1);
      expect(r.issues, isEmpty);
    }
  });

  test('can translate or preserve an exception after conditional cleanup', () {
    expect(
      check('throw DomainError(e);', expected: 'throw DomainError').issues,
      isEmpty,
    );
    expect(
      check(
        'if (expired) { clear(); } rethrow;',
        expected: 'rethrow',
        request: 'return await api.get();',
      ).issues,
      isEmpty,
    );
  });

  for (final handler in [
    'return Ok([]);',
    'if (offline) return Failure(e);',
    'if (offline) { return Failure(e); } else { rethrow; }',
    'if (retry) throw Other(); return Failure(e);',
    'return null;',
    'log(e);',
    'return Failure(throw e);',
    'throw Failure(e);',
    'return Failure(e) ?? Ok();',
    'return other.Failure(e);',
    'return const other.Failure();',
  ]) {
    test('rejects $handler', () => expect(check(handler).passed, isFalse));
  }

  test('does not mistake a returned future for an awaited one', () {
    expect(
      check(
        'return Failure(e);',
        request: 'return api.get();',
      ).issues.single.message,
      contains('await api.get'),
    );
  });

  test('rejects wrong handlers, unprotected paths and overriding finally', () {
    const handler = 'return Failure(e);';
    for (final report in [
      check(handler, type: 'catch (e)'),
      check(handler, type: 'on Exception catch (e)'),
      check(handler, request: 'return Ok([]);'),
      check(
        handler,
        request: 'if (cached) return Ok([]); return await api.get();',
      ),
      check(handler, suffix: 'finally { return Ok([]); }'),
      check(handler, expected: 'ignore'),
    ]) {
      expect(report.passed, isFalse);
    }
  });
}
