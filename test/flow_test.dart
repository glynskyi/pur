import 'package:pur/pur.dart';
import 'package:test/test.dart';

ContractReport check(String steps, String body) => checkContracts('''
/// @sequence $steps
Future<void> sync(int id, Object old) async { $body }
''');

void main() {
  const persist =
      'saved = await api.save(id, old)\n/// -> await cache.put(id, saved)';
  const read = 'final updated = await api.save(id, old);';
  test('tracks immutable aliases by declaration and records continuations', () {
    final report = check(persist, '''
      $read
      final alias = (updated);
      if (id > 0) { await cache.put(id, alias); }
      else { await cache.put(id, (updated)); }
    ''');
    expect(report.issues, isEmpty);
    expect(
      report.contracts.single,
      'sync @sequence saved = await api.save(id, old) -> await cache.put(id, saved)',
    );
  });

  for (final (body, code) in [
    ('$read await cache.put(id, old);', 'argument_mismatch'),
    ('$read await cache.put(id, updated, false);', 'argument_mismatch'),
    ('$read await cache.put(updated, id);', 'argument_mismatch'),
    (
      '$read { final updated = old; await cache.put(id, updated); }',
      'argument_mismatch',
    ),
    (
      '$read var alias = updated; await cache.put(id, alias);',
      'argument_mismatch',
    ),
    (
      '$read if (id > 0) return; await cache.put(id, updated);',
      'sequence_failed',
    ),
    (
      'var u = await api.save(id, old); await cache.put(id, u);',
      'binding_failed',
    ),
    ('await api.save(id, old); await cache.put(id, old);', 'binding_failed'),
    ('late $read await cache.put(id, updated);', 'unsupported'),
    (
      'final u = await api?.save(id, old); await cache.put(id, u);',
      'unsupported',
    ),
  ]) {
    test(
      'rejects $body',
      () => expect(check(persist, body).issues.single.code, code),
    );
  }
  test('keeps separate bindings on different branches', () {
    expect(
      check(persist, '''
      if (id > 0) { $read await cache.put(id, updated); return; }
      final x = await api.save(id, old);
      await cache.put(id, x);
    ''').issues,
      isEmpty,
    );
    expect(
      check(persist, '''
      if (id > 0) { $read } else { $read }
      final updated = old; await cache.put(id, updated);
    ''').issues.single.code,
      'argument_mismatch',
    );
  });
  test('checks nested arguments, named fields and explicit wildcards', () {
    const steps =
        'emit(state.copyWith(item: old, undo: _)) -> await api.save(id, old)';
    const body =
        'emit(state.copyWith(undo: () => snapshot(), item: old)); await api.save(id, old);';
    expect(check(steps, body).issues, isEmpty);
    for (final bad in ['item: id', 'other: old', 'item: old, more: old']) {
      expect(
        check(steps, body.replaceFirst('item: old', bad)).issues.single.code,
        'argument_mismatch',
      );
    }
    expect(check('emit(Ready())', 'emit(const Ready());').issues, isEmpty);
    expect(
      check('emit(Ready())', 'emit(Ready(id));').issues.single.code,
      'argument_mismatch',
    );
  });
  test('compares derived flags and properties of the actual result', () {
    const steps =
        's = await api.fetch(key: item.id, days: 7) -> set(id: s.id, exists: s != null)';
    const body =
        'final x = await api.fetch(days: 7, key: item.id); set(exists: x != null, id: x.id);';
    expect(check(steps, body).issues, isEmpty);
    for (final (from, to) in [
      ('!=', '=='),
      ('x.id', 'item.id'),
      ('7', '8'),
      ('item.id', 'item?.id'),
    ]) {
      expect(
        check(steps, body.replaceFirst(from, to)).issues.single.code,
        'argument_mismatch',
      );
    }
  });
  for (final malformed in [
    'x = f -> x = g(x) -> h(x)',
    'x = f -> g(xx)',
    'x = f -> g(x: other)',
    '_ = f -> g(_)',
    'f(id + 1)',
    'f() trailing',
    'f()?.then()',
    'f() ; g()',
    'f<T>(old)',
    'f(,)',
  ]) {
    test('rejects invalid $malformed', () {
      expect(check(malformed, 'f();').issues.single.code, 'invalid_contract');
    });
  }
  group('terminal try', () {
    const steps = 'try items = await repo.list(id) -> emit(Ready(items))';
    const load = 'final result = await repo.list(id); emit(Ready(result));';
    test('checks success after a guard or loading state, leaving the catch to @emits', () {
      const body =
          'if (id == 0) return; emit(Loading()); try { $load } catch (e) { emit(Failed(e)); }';
      expect(check(steps, body).issues, isEmpty);
      expect(
        check(
          steps,
          body.replaceFirst('Ready(result)', 'Ready(old)'),
        ).issues.single.code,
        'argument_mismatch',
      );
      expect(
        check(
          steps,
          body.replaceFirst(load, 'if (id < 0) return; $load'),
        ).issues.single.code,
        'sequence_failed',
      );
      expect(
        check(
          steps,
          'try { throw old; } catch (e) { $load }',
        ).issues.single.code,
        'sequence_failed',
      );
    });
    for (final body in [
      load,
      'try { $load } finally { audit(); }',
      'try { $load } catch (_) {} finally { audit(); }',
      'try { $load } catch (_) {} audit();',
      'return; try { $load } catch (_) {}',
      'try { $load } catch (_) {} try { $load } catch (_) {}',
      'try { try { $load } catch (_) {} } catch (_) {}',
    ]) {
      test(
        'rejects $body',
        () => expect(check(steps, body).issues.single.code, 'unsupported'),
      );
    }
  });
  test('a state built by a shorthand factory carries the bound value', () {
    const contract = 'v = await api.fetch() -> emit(.ready(v))';
    const body = 'final item = await api.fetch(); emit(.ready(item));';
    expect(check(contract, body).issues, isEmpty);
    expect(
      check(
        contract,
        body.replaceFirst('ready(item)', 'ready(old)'),
      ).issues.single.code,
      'argument_mismatch',
    );
  });
}
