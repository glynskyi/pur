import 'dart:async';
import 'dart:io';

import 'package:pur/pur.dart';
import 'package:test/test.dart';

import '../example/composition.dart';
import '../example/errors.dart';
import '../example/events.dart';
import '../example/main.dart' as invoices;
import '../example/rules.dart';
import '../example/workflows.dart';

void main() {
  test('every documented example is checked', () {
    var count = 0;
    for (final file in Directory('example').listSync().whereType<File>()) {
      if (!file.path.endsWith('.dart')) continue;
      final report = checkContracts(file.readAsStringSync(), path: file.path);
      expect(report.issues, isEmpty);
      count += report.clauses;
    }
    expect(count, 43);
  });

  test('the introductory mistake produces the documented inputs', () {
    final code = File('example/main.dart')
        .readAsStringSync()
        .replaceFirst('return 0;', 'return subtotal - coupon;');
    final issue = checkContracts(code).issues.single;
    expect(issue.message, contains('subtotal=0, coupon=1, result=-1'));
  });

  test('business boundaries', () {
    expect(invoices.amountDue(1, 2), 0);
    expect(stockAfterReservation(7, 8), 7);
    expect(pageSize(-1), 1);
    expect(canInvite(paid: true, seats: 0), isFalse);
    expect(nextDelay(31), 60);
    expect(Shipping.express.days, 1);
  });

  test('credit checks and escalation agree with the verified examples', () {
    expect(purchase(10, 11), 10);
    expect(purchase(10, 10), 0);
    expect(purchase(10, 4), 6);
    expect(Severity.low.escalate(.critical), Severity.critical);
    expect(Severity.critical.escalate(.normal), Severity.critical);
    expect(Severity.normal.wireCode, 10);
  });

  test('balance refresh preserves both payloads and emission order', () async {
    final error = TimeoutException('offline');
    for (final success in [true, false]) {
      final bloc = BalanceBloc(() async => success ? 50 : throw error);
      final done = expectLater(
        bloc.stream,
        emitsInOrder([
          isA<Loading>(),
          if (success)
            isA<Loaded>().having((s) => s.cents, 'cents', 50)
          else
            isA<Failed>().having((s) => s.error, 'error', same(error)),
        ]),
      );
      bloc.add(Refresh());
      await done;
      await bloc.close();
    }
  });

  test('the saved payload reaches the cache before notification', () async {
    final io = _NotesStore();
    final notes = Notes(io, io);
    await notes.save(' hello ', () => io.history.add('notify'));
    expect(io.history, ['save', 'put hello', 'notify']);
    await notes.remove('id', synced: false);
    expect(io.history.last, 'evict');
    await notes.optimisticSave('new', io.history.add);
    expect(io.history.sublist(io.history.length - 2), ['new', 'save']);
  });

  test(
    'a cache-first stream waits for the write before the next event',
    () async {
      final started = Completer<void>();
      final commit = Completer<void>();
      final feed = Feed((_) async => 'old', (_) async => 'new', (key, value) {
        expect((key, value), ('article', 'new'));
        started.complete();
        return commit.future;
      });
      final seen = <String>[];
      final done = feed.watch('article').forEach(seen.add);
      await started.future;
      expect(seen, ['old']);
      commit.complete();
      await done;
      expect(seen, ['old', 'new']);
    },
  );

  test('the result mapper preserves the products and retry message', () {
    final items = ['Desk'];
    expect((present(Success(items)) as Products).items, same(items));
    expect((present(Failure('Offline')) as RetryView).message, 'Offline');
  });

  test(
    'an asynchronously delivered timeout takes the intended channel',
    () async {
      final error = TimeoutException('offline');
      final catalog = Catalog(_FailingCatalog(error));
      expect(label(await catalog.asResult()), 'Try again');
      await expectLater(
        catalog.translate(),
        throwsA(isA<CatalogUnavailable>()),
      );
      var called = false;
      await expectLater(
        catalog.propagate(() => called = true),
        throwsA(same(error)),
      );
      expect(called, isTrue);
    },
  );

  test('an unrelated exception still reaches the caller of asResult', () async {
    final error = FormatException('malformed response');
    final catalog = Catalog(_FailingCatalog(error));
    await expectLater(catalog.asResult(), throwsA(same(error)));
  });

  test(
    'sequential registration plus an awaited write preserves increments',
    () async {
      final history = <int>[];
      final bloc = CartBloc((n) async {
        await Future<void>.delayed(Duration.zero);
        history.add(n);
      });
      final done = expectLater(bloc.stream, emitsInOrder([2, 5]));
      bloc
        ..add(AddItem(2))
        ..add(AddItem(3));
      await done;
      await bloc.close();
      expect(history, [2, 5]);
    },
  );

  test('a late search response cannot replace a newer one', () async {
    final firstStarted = Completer<void>();
    final firstResult = Completer<List<String>>();
    final bloc = SearchBloc((query) async {
      if (query == 'a') {
        firstStarted.complete();
        return firstResult.future;
      }
      return [query];
    });
    bloc.add(Search('a'));
    await firstStarted.future;
    final next = bloc.stream.first;
    bloc.add(Search('ab'));
    expect(await next, ['ab']);
    firstResult.complete(['a']);
    await Future<void>.delayed(Duration.zero);
    await bloc.close();
    expect(bloc.state, ['ab']);
  });
}

final class _FailingCatalog(final Exception error) implements CatalogApi {
  @override
  Future<List<String>> fetch() => Future.error(error);
}

final class _NotesStore() implements NotesApi, NotesCache {
  final history = <String>[];
  @override
  Future<String> save(String text) async {
    history.add('save');
    return text.trim();
  }

  @override
  Future<void> delete(String id) async => history.add('delete');
  @override
  Future<void> put(String text) async => history.add('put $text');
  @override
  Future<void> evict(String id) async => history.add('evict');
}
