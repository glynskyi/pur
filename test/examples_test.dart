import 'dart:async';
import 'dart:io';

import 'package:pur/pur.dart';
import 'package:test/test.dart';

import '../example/cache.dart' as shelf;
import '../example/composition.dart';
import '../example/collections.dart';
import '../example/delivery.dart' as delivery;
import '../example/errors.dart';
import '../example/events.dart';
import '../example/intervals.dart';
import '../example/invariants.dart' as loops;
import '../example/laws.dart';
import '../example/main.dart' as invoices;
import '../example/reductions.dart';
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
    expect(count, 147);
  });

  test('collection laws keep successful IDs and the last value per key', () {
    expect(['7', '?', '2', '7'].parsed(int.tryParse), [7, 2, 7]);
    expect(byId([(1, 'old'), (1, 'new'), (2, 'two')]), {1: 'new', 2: 'two'});
  });

  test('loop examples cover empty inputs, the first match and renames', () {
    expect(loops.transfer(4), 4);
    expect(loops.firstAbove([], 5), -1);
    expect(loops.firstAbove([5, 2], 5), -1);
    expect(loops.firstAbove([5, 6, 9], 5), 1);
    const stop = loops.Stop(1, null);
    expect(loops.sameStops([], []), isTrue);
    expect(loops.sameStops([stop], []), isFalse);
    expect(loops.sameStops([stop], [stop]), isTrue);
    expect(loops.sameStops([stop], [const loops.Stop(1, 'Dock')]), isFalse);
  });

  test('reduce readings and evaluate a key even for a singleton', () {
    expect(countOverdue([-2, 0, 1, 1]), 2);
    expect(loggedMinutes([]), 0);
    expect(loggedMinutes(List.filled(31, 1440)), 44640);
    expect(peakDemand([-3, -1, -5]), -1);
    var calls = 0;
    expect(
      [42].computeKeys((value) {
        calls++;
        return value;
      }),
      [42],
    );
    expect(calls, 1);
  });

  test('page offsets keep repeats and exclude the upper endpoint', () {
    expect(pageNumbers([-1, 0, 3, 0, 4], 4), [1, 4, 1]);
    expect(pageNumbers([0], 0), isEmpty);
  });

  test(
    'pin on a cold shelf, replace one item and preserve other accounts',
    () async {
      var revision = 0;
      final library = shelf.Library(
        shelf.MemoryStore(),
        (id) async => shelf.Article(id, 'revision ${++revision}'),
      );
      final first = await library.pin('a', '1');
      expect(library.saved('a').single, same(first));
      final second = await library.pin('a', '2');
      final other = await library.pin('b', '1');
      final updated = await library.pin('a', '1');
      expect(library.saved('a'), [second, updated]);
      expect(library.saved('b'), [other]);
    },
  );

  test(
    'an unfinished write blocks success and rejection reaches the caller',
    () async {
      final store = _GateStore();
      final library = shelf.Library(
        store,
        (id) async => shelf.Article(id, 'New'),
      );
      var finished = false;
      final operation = library.pin('a', '1').whenComplete(() {
        finished = true;
      });
      final rejection = expectLater(
        operation,
        throwsA(isA<shelf.WriteRejected>()),
      );
      await store.started.future;
      await pumpEventQueue();
      expect(finished, isFalse);
      store.gate.complete(false);
      await rejection;
      expect(library.saved('a'), isEmpty);
      final saved = await library.pin('a', '1');
      expect(library.saved('a').single, same(saved));
    },
  );

  test('a change of shift keeps duplicate scans in their original order', () {
    final start = DateTime.utc(2026, 1, 4);
    final change = start.add(const Duration(hours: 23));
    final end = change.add(const Duration(hours: 25));
    const tick = Duration(microseconds: 1);
    final scans = [
      Scan(start.subtract(tick), 'outside'),
      Scan(start, 'early'),
      Scan(change.subtract(tick), 'last'),
      Scan(change, 'A'),
      Scan(change.toLocal(), 'B'),
      Scan(change, 'A'),
      Scan(end, 'outside'),
    ];
    final early = inWindow(scans, start, change);
    final late = inWindow(scans, change, end);
    expect(early.map((s) => s.parcelId), ['early', 'last']);
    expect(late.map((s) => s.parcelId), ['A', 'B', 'A']);
    for (final s in [...early, ...late]) {
      expect(shiftsFor(s.at, start, change, end), 1);
    }
    expect(inWindow(scans, change, change), isEmpty);
    expect(inWindow(scans, end, start), isEmpty);
  });

  test('only pending parcels disappear, and earlier updates stay last', () {
    final old = delivery.Update('first', 'old');
    final batch = [
      delivery.Response(delivery.Parcel('second', 'new')),
      delivery.Response(null),
      delivery.Response(delivery.Parcel('third', 'last')),
    ];
    final result = delivery.timeline(batch, [old]);
    expect(result.history.map((u) => (u.orderId, u.tracking)), [
      ('second', 'new'),
      ('third', 'last'),
      ('first', 'old'),
    ]);
  });

  test('the retry link belongs to the mapped failure view', () {
    expect(retryRoute(present(Failure('Offline'))), '/catalog/retry');
    expect(retryRoute(present(Success(['Tea']))), isNull);
  });

  test('preserves repeated keys and represents empty groups', () {
    final printed = labels(const [Pick('A', 1), Pick('A', 2)]);
    expect(printed.map((e) => e.quantity), [1, 2]);
    expect(departures([]).every((item) => item.occupied == 0), isTrue);
    final items = departures(const [
      Booking(8, 3),
      Booking(1, 1),
      Booking(8, 4),
    ]);
    expect(items.map((e) => e.slot), List.generate(8, (i) => i + 1));
    expect(items.map((e) => e.occupied), [1, 0, 0, 0, 0, 0, 0, 7]);
  });

  test('keeps channel labels as well as the nested total', () {
    final start = DateTime.utc(2026, 1, 1);
    final end = DateTime.utc(2026, 1, 1, 23);
    expect(channelOf(Online(start, 3)), Channel.web);
    expect(channelOf(InStore(end, 4)), Channel.shop);
    final slots = hourly([Online(end, 3), InStore(start, 4), Online(end, 5)]);
    expect(slots, hasLength(24));
    expect(
      slots.first.channels.singleWhere((r) => r.channel == .shop).amount,
      4,
    );
    expect(slots.last.channels.singleWhere((r) => r.channel == .web).amount, 8);
    expect(
      slots.expand((s) => s.channels).fold<int>(0, (n, r) => n + r.amount),
      12,
    );
  });

  test('the introductory mistake produces the documented inputs', () {
    final code = File('example/main.dart')
        .readAsStringSync()
        .replaceFirst('return 0;', 'return subtotal - coupon;');
    final issue = checkContracts(code).issues.single;
    expect(issue.message, contains('subtotal=0, coupon=1, result=-1'));
  });

  test('the day boundary must belong to exactly one window', () {
    for (final time in [0, 22, 23, 24, 47]) {
      expect(matchingWindows(time, 0, 23, 48), 1);
    }
    final rules = File('example/rules.dart').readAsStringSync();
    for (final (before, after, count) in [
      ('split <= time', 'split < time', 0),
      ('time < split', 'time <= split', 2),
    ]) {
      final issue = checkContracts(rules.replaceFirst(before, after))
          .issues
          .single;
      expect(issue.code, 'ensures_failed');
      expect(issue.message, contains('result=$count'));
    }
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

  test('a skipped poll cannot invalidate the initial selection', () async {
    final result = Completer<String>();
    var calls = 0;
    final bloc = TrackingBloc((id) {
      calls++;
      return result.future;
    });
    addTearDown(bloc.close);
    bloc
      ..add(Track('A'))
      ..add(Poll());
    await pumpEventQueue();
    expect(calls, 1);
    result.complete('Paris');
    await pumpEventQueue();
    expect((bloc.state as Located).city, 'Paris');
  });

  for (final outcome in ['data', 'error']) {
    test('late poll $outcome cannot replace a new selection', () async {
      final pollStarted = Completer<void>();
      final pollResult = Completer<String>();
      var first = true;
      final bloc = TrackingBloc((id) async {
        if (id == 'B') return 'Oslo';
        if (first) {
          first = false;
          return 'Paris';
        }
        pollStarted.complete();
        return pollResult.future;
      });
      addTearDown(bloc.close);
      Future<TrackingState> track(String parcel) {
        final ready = bloc.stream.firstWhere((s) => s is Located);
        bloc.add(Track(parcel));
        return ready;
      }

      await track('A');
      bloc.add(Poll());
      await pollStarted.future;
      final fresh = await track('B');
      expect((fresh as Located).city, 'Oslo');
      if (outcome == 'error') {
        pollResult.completeError(TimeoutException('offline'));
      } else {
        pollResult.complete('Berlin');
      }
      await pumpEventQueue();
      expect(bloc.state, same(fresh));
    });
  }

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

final class _GateStore() extends shelf.MemoryStore {
  final started = Completer<void>();
  final gate = Completer<bool>();

  @override
  Future<bool> put(String key, List<shelf.Article> items) async {
    if (!started.isCompleted) {
      started.complete();
      return gate.future;
    }
    return super.put(key, items);
  }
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
