import 'dart:io';

import 'package:pur/pur.dart';
import 'package:test/test.dart';

void main() {
  String fixture(String name) =>
      File('example/catalog/lib/$name.dart').readAsStringSync();
  final root = fixture('inventory');
  final load = fixture('load_products');
  final live = fixture('live_catalog');
  final api = fixture('catalog');
  ContractReport check({
    String? entry,
    String? action,
    String? repo,
    String? binding,
  }) => checkContracts(
    entry ?? root,
    path: 'package:catalog/inventory.dart',
    imports: {
      'load_products.dart': action ?? load,
      'catalog.dart': binding ?? api,
      'live_catalog.dart': repo ?? live,
    },
  );
  void fails(ContractReport report, String code, [String? cause]) {
    expect(report.passed, isFalse);
    expect(
      report.issues.any(
        (i) => i.code == code && (cause == null || i.message.contains(cause)),
      ),
      isTrue,
      reason: report.issues.join('\n'),
    );
  }

  test(
    'two callers preserve both success values and failure objects at runtime',
    () async {
      final result = await Process.run(Platform.resolvedExecutable, [
        'example/catalog/lib/main.dart',
      ]);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      expect(result.stdout, contains('Both adapters preserved'));
    },
  );

  test('the handler and the Result adapter share an error origin', () {
    final report = check();
    expect(report.issues, isEmpty);
    final first = report.failureProofs.first;
    expect(first.sourceUri, 'package:catalog/live_catalog.dart');
    expect(first.sourceLine, 11);
    expect(first.handlerLine, 19);
    expect(first.declaration, 'InventoryBloc.refresh');
    expect(first.calls.map((c) => c.callee), [
      'LoadProducts.run',
      'LiveCatalog.products',
    ]);
    expect(first.calls.last.via, 'Catalog.products');
    expect(first.before, isEmpty);
    expect(first.skipped, ['emit']);
    expect(first.outcome, 'emit(Failed(error))');
    expect(report.failureProofs.last.outcome, 'return Failed(error)');
    expect(report.failureProofs.last.skipped, ['Ready']);
    expect(first.toJson()['source'], '_api.fetch');
    expect(report.failureProofs.clear, throwsUnsupportedError);
    expect(first.calls.clear, throwsUnsupportedError);
    expect(first.skipped.clear, throwsUnsupportedError);
    expect(report.sequenceProofs.single.steps.last, 'emit(Ready(items))');
  });

  test('catch identity, action and kind all matter', () {
    final renamed = root.replaceAll('cause', 'e');
    expect(check(entry: renamed).issues, isEmpty);
    for (final replacement in [
      'emit(Ready([]));',
      'emit(Failed(Exception()));',
      'emit(Failed(error));',
      'emit(Failed(cause)); emit(Ready([]));',
      'if (true) emit(Failed(cause));',
      'rethrow;',
      '',
    ]) {
      final r = check(
        entry: root.replaceFirst('emit(Failed(cause));', replacement),
      );
      fails(r, 'handler_failed');
      expect(r.failureProofs.single.declaration, 'InventoryQuery.run');
    }
    for (final replacement in [
      'return Ready([]);',
      'throw Failed(cause);',
      'return Failed(other);',
    ]) {
      fails(
        check(entry: root.replaceFirst('return Failed(cause);', replacement)),
        'handler_failed',
      );
    }
  });

  test('removing the origin or returning a different list loses the proof', () {
    for (final edit in [
      live.replaceFirst('return items;', 'return [];'),
      live.replaceFirst('await _api.fetch(id);', '_api.fetch(id);'),
      live.replaceFirst('await _api.fetch(id);', 'await _api.fetch(0);'),
      live.replaceFirst(
        'Future<List<int>> products',
        'Future<Iterable<int>> products',
      ),
    ]) {
      final report = check(repo: edit);
      fails(report, 'unproved_callee', 'live_catalog.dart');
      expect(report.failureProofs, isEmpty);
    }
    final changed = check(repo: live.replaceAll('_api.fetch', '_api.read'));
    fails(changed, 'failure_source');
    expect(changed.failureProofs, isEmpty);
    fails(
      check(binding: api.replaceFirst('LiveCatalog', 'Missing')),
      'unproved_callee',
    );
  });

  test('transparent rethrow composes, swallowing and remapping do not', () {
    String trap(String action) => load
        .replaceFirst('sequence return', 'sequence try return')
        .replaceFirst(
          'return await _catalog.products(store);',
          'try { return await _catalog.products(store); } catch (e) { $action }',
        );
    final r = check(action: trap('rethrow;'));
    expect(r.issues, isEmpty);
    expect(r.failureProofs, hasLength(2));
    for (final action in [
      'return [];',
      'throw e;',
      'throw Exception();',
      'log(e); rethrow;',
    ]) {
      final bad = check(action: trap(action));
      fails(bad, 'unproved_callee', 'intercepted_error');
      expect(bad.failureProofs, isEmpty);
    }
  });

  test('typed catches, recovery after try and finally cannot justify the error rule', () {
    for (final change in [
      root.replaceAll('catch (cause)', 'on Exception catch (cause)'),
      root.replaceAll(
        'catch (cause)',
        'on StateError catch (_) { rethrow; } catch (cause)',
      ),
      root.replaceFirst(
        'emit(Failed(cause));',
        'emit(Failed(cause)); } finally { emit(Ready([]));',
      ),
      root.replaceFirst(
        'emit(Failed(cause));\n    }',
        'emit(Failed(cause));\n    } emit(Ready([]));',
      ),
      root.replaceFirst('try {', 'emit(Ready([])); try {'),
    ]) {
      final r = check(entry: change);
      expect(r.passed, isFalse);
      expect(
        r.failureProofs.map((p) => p.declaration),
        isNot(contains('InventoryBloc.refresh')),
      );
    }
  });

  test(
    'a successful await of an empty implementation does not prove a write',
    () {
      const source = """
import 'service.dart';
/// @sequence try await repo.send(event.id) -> emit(Saved())
/// @on transport.put -> emit(Failed(error))
Future<void> save(Service repo, Event event, void Function(Object) emit) async {
  try {
    await repo.send(event.id);
    emit(Saved());
  } catch (problem) {
    emit(Failed(problem));
  }
}
""";
      const service = """
abstract class Service {
  /// @sequence from Storage in 'storage.dart'
  Future<void> send(int id);
}
""";
      const storage = """
import 'service.dart';
class Storage implements Service {
  /// @sequence await transport.put(id)
  Future<void> send(int id) async { await transport.put(id); }
}
""";
      ContractReport verify(String implementation) => checkContracts(
        source,
        imports: {'service.dart': service, 'storage.dart': implementation},
      );
      final ok = verify(storage);
      expect(ok.issues, isEmpty);
      expect(ok.failureProofs.single.calls.single.via, 'Service.send');
      final stub = verify(storage.replaceFirst('await transport.put(id);', ''));
      fails(stub, 'unproved_callee', 'sequence_failed');
      expect(stub.failureProofs, isEmpty);
      final local = source.replaceFirst('/// @on', '/// Without');
      expect(checkContracts(local).passed, isTrue);
    },
  );

  test('return await forwards the same value across an eager local', () {
    final directReturn = live
        .replaceFirst(
          'reply = await _api.fetch(id) -> return reply',
          'return await _api.fetch(id)',
        )
        .replaceFirst(
          'final items = await _api.fetch(id);\n    return items;',
          'return await _api.fetch(id);',
        );
    final r = check(repo: directReturn);
    expect(r.issues, isEmpty);
    expect(r.failureProofs, hasLength(2));
    expect(r.sequenceProofs.single.steps.last, 'emit(Ready(items))');
  });

  const direct = '''
/// @sequence try await api.save(id) -> emit(Ready(id))
/// @on api.save -> log(error, stack) -> emit(Failed(error))
Future<void> save(int id) async {
  try {
    await api.save(id);
    emit(Ready(id));
  } catch (cause, trace) {
    log(cause, trace);
    emit(Failed(cause));
  }
}
''';

  test('stack identity and order, including guarded silent refresh', () {
    final guarded = direct.replaceFirst(
      'try {',
      'if (state is! Ready) return; try {',
    );
    expect(checkContracts(guarded).issues, isEmpty);
    final silent = guarded
        .replaceFirst('log(error, stack) -> emit(Failed(error))', 'none')
        .replaceFirst('log(cause, trace);\n    emit(Failed(cause));', '');
    expect(checkContracts(silent).issues, isEmpty);
    fails(
      checkContracts(
        silent.replaceFirst(
          'catch (cause, trace) {',
          'catch (cause, trace) { emit(Ready(id));',
        ),
      ),
      'handler_failed',
    );
    for (final log in [
      'log(trace, cause);',
      'log(cause, stack);',
      'emit(Ready(id));',
      'log(cause, trace); emit(Ready(id));',
    ]) {
      fails(
        checkContracts(direct.replaceFirst('log(cause, trace);', log)),
        'handler_failed',
      );
    }
    final mapped = direct
        .replaceFirst(
          'log(error, stack) -> emit(Failed(error))',
          'throw Offline(error)',
        )
        .replaceFirst(
          'log(cause, trace);\n    emit(Failed(cause));',
          'throw Offline(cause);',
        );
    expect(checkContracts(mapped).issues, isEmpty);
    fails(
      checkContracts(mapped.replaceFirst('throw Offline(cause);', 'rethrow;')),
      'handler_failed',
    );
  });

  test('missing, unawaited and repeated sources cannot justify an outcome', () {
    for (final s in [
      direct.replaceFirst('@on api.save', '@on api.remove'),
      direct.replaceAll('await api.save', 'api.save'),
      direct
          .replaceFirst('try await', 'try await api.save(id) -> await')
          .replaceFirst(
            'await api.save(id);',
            'await api.save(id); await api.save(id);',
          ),
    ]) {
      final r = checkContracts(s);
      fails(r, 'failure_source');
      expect(r.failureProofs, isEmpty);
    }
  });

  test('a failed write skips only the remaining operations and excludes sibling routes', () {
    const source = """
import 'helpers.dart';
/// @sequence await send() -> await cache() -> notify()
/// @on client.send -> rethrow
/// @on db.put -> rethrow
Future<void> store() async {
  await send();
  await cache();
  notify();
}
""";
    const helpers = '''
/// @sequence await client.send()
Future<void> send() async { await client.send(); }
/// @sequence await db.put()
Future<void> cache() async { await db.put(); }
''';
    final r = checkContracts(source, imports: {'helpers.dart': helpers});
    expect(r.issues, isEmpty);
    final first = r.failureProofs.first, last = r.failureProofs.last;
    expect(first.calls.single.callee, 'send');
    expect(first.handlerLine, isNull);
    expect(first.skipped, ['db.put', 'notify']);
    expect(last.calls.single.callee, 'cache');
    expect(last.before, ['client.send']);
    expect(last.skipped, ['notify']);
    fails(
      checkContracts(
        source.replaceFirst('-> rethrow', '-> none'),
        imports: {'helpers.dart': helpers},
      ),
      'handler_failed',
    );
  });
}
