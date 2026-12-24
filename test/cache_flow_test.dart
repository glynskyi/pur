import 'package:pur/pur.dart';
import 'package:test/test.dart';

void main() {
  group('return the stored result', () {
    const rule =
        'fresh = await api.read(id) -> await cache.put(id, fresh) -> return fresh';
    const load = 'final item = await api.read(id);';
    const write = 'await cache.put(id, item);';
    ContractReport check(String body, [String contract = rule]) =>
        checkContracts('''
/// @sequence $contract
Future<Item> read(int id) async { $body }
''');
    test('preserves the declaration including aliases and branch joins', () {
      expect(
        check('$load $write final alias = (item); return alias;').issues,
        isEmpty,
      );
      expect(
        check(
          'if (a) { $load $write return item; } $load $write return (item);',
        ).issues,
        isEmpty,
      );
      expect(
        check(
          '$load return item;',
          'x = await api.read(id) -> return x',
        ).issues,
        isEmpty,
      );
    });
    for (final (body, code) in [
      ('$load $write return stale;', 'argument_mismatch'),
      ('$load $write final fresh = stale; return fresh;', 'argument_mismatch'),
      (
        '$load $write if (a) { final item = old; return item; } return item;',
        'argument_mismatch',
      ),
      ('$load $write var alias = item; return alias;', 'argument_mismatch'),
      ('$load $write return item.copy();', 'argument_mismatch'),
      ('$load cache.put(id, item); return item;', 'sequence_failed'),
      ('$load if (skip) return item; $write return item;', 'sequence_failed'),
      ('$load $write', 'sequence_failed'),
      ('$load $write return;', 'sequence_failed'),
      ('$load $write return await api.read(id);', 'argument_mismatch'),
      ('$load await cache.put(other, item); return item;', 'argument_mismatch'),
    ]) {
      test('rejects $body', () => expect(check(body).issues.single.code, code));
    }
    for (final invalid in [
      '$rule -> notify()',
      'x = read() -> return unknown',
      'x = read() -> yield x -> return x',
    ]) {
      test(
        'rejects $invalid',
        () => expect(check('', invalid).issues.single.code, 'invalid_contract'),
      );
    }
  });

  group('callback lifetime', () {
    const rule = 'lock.run -> store.put';
    const write = 'await store.put(key, item);';
    const call = 'lock.run(() async { $write })';
    ContractReport check(
      String body, {
      String clause = rule,
      String type = 'Future<void>',
    }) => checkContracts('/// @awaits $clause\n$type update() $body');
    test('the outer Future can be awaited or returned', () {
      for (final body in [
        'async { await $call; }',
        '{ return ($call); }',
        '=> $call;',
        'async => await $call;',
      ]) {
        expect(check(body).issues, isEmpty, reason: body);
      }
      expect(
        checkContracts(
          'class C {\n/// @awaits $rule\nFuture<void> save() => $call;\n}',
        ).issues,
        isEmpty,
      );
    });
    test('ordinary @awaits stays local', () {
      expect(
        check('async { await $call; }', clause: 'store.put').issues.single.code,
        'awaits_failed',
      );
      expect(
        check('=> $call;', type: 'void').issues.single.code,
        'awaits_failed',
      );
    });
    for (final body in [
      '$call;',
      'await lock.run(() async { store.put(key,item); });',
      'await lock.run(() async { await other.put(key,item); });',
      'await lock.run(() async { later(() async { $write }); });',
      'await lock.run(() async { if (ok) { $write } else { store.put(key,item); } });',
      'await $call; await lock.run(() async {});',
      'await $call; $write',
      'await $call; await $call; store.put(key,item);',
      'await lock?.run(() async { $write });',
      'await lock.run(callback);',
      'await lock.run(() async* { $write });',
      'unawaited($call);',
      write,
    ]) {
      test(
        'rejects $body',
        () => expect(check('async { $body }').passed, isFalse),
      );
    }
    for (final invalid in [
      'a ->',
      'a -> b -> c',
      'run -> run',
      'a, b -> c',
      'a -> b()',
    ]) {
      test(
        'invalid $invalid',
        () => expect(
          check('{}', clause: invalid).issues.single.code,
          'invalid_contract',
        ),
      );
    }
  });
}
