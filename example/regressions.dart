// Run from a checkout with 'dart run example/regressions.dart'.
// Each edit stays in memory. The checked Dart files are never overwritten.
import 'dart:io';

import 'package:pur/pur.dart';

void main() {
  String read(String name) =>
      File.fromUri(Platform.script.resolve(name)).readAsStringSync();

  void check(String path, String title, String source, {String? failure}) {
    final report = checkContracts(source, path: path);
    if (report.clauses == 0 ||
        (failure != null
            ? report.issues.length != 1 || report.issues.single.code != failure
            : !report.passed)) {
      throw StateError('Unexpected result for $title. ${report.issues}');
    }
    print('$title — ${failure != null ? report.issues.single : "passed"}');
  }

  final cache = read('cache.dart');
  check('cache.dart', 'Offline reading list', cache);
  check(
    'cache.dart',
    'Read and write different keys',
    cache.replaceFirst("store.get('saved/", "store.get('archive/"),
    failure: 'key_mismatch',
  );
  check(
    'cache.dart',
    'Lose a pin on an empty shelf',
    cache.replaceFirst(
      '[...old.where((a) => a.id != id), article]',
      'old.map((a) => a.id == id ? article : a).toList()',
    ),
    failure: 'argument_mismatch',
  );
  check(
    'cache.dart',
    'Return a stale article',
    cache.replaceFirst('return article;', 'return old.first;'),
    failure: 'argument_mismatch',
  );

  final events = read('events.dart');
  check('events.dart', 'Search and parcel tracking', events);
  check(
    'events.dart',
    'Let a failed poll overwrite a new parcel',
    events.replaceFirst(
      'if (request == _revision) emit(TrackingFailed(error));',
      'emit(TrackingFailed(error));',
    ),
    failure: 'stale_emit',
  );
  check(
    'events.dart',
    'Cancel an active search and skip its replacement',
    events.replaceFirst(
      'final matches =',
      'if (event.query.isEmpty) return; final matches =',
    ),
    failure: 'cancelled_request',
  );

  final catalog = read('errors.dart');
  check('errors.dart', 'Original catalog', catalog);
  check(
    'errors.dart',
    'Check the wrong view before offering retry',
    catalog.replaceFirst('if (view is RetryView)', 'if (view is Products)'),
    failure: 'mapping_failed',
  );

  final rules = read('rules.dart');
  check('rules.dart', 'Adjacent time windows', rules);
  check(
    'rules.dart',
    'Exclude midnight from both days',
    rules.replaceFirst('split <= time', 'split < time'),
    failure: 'ensures_failed',
  );

  final intervals = read('intervals.dart');
  check('intervals.dart', 'Parcel scans by shift', intervals);
  check(
    'intervals.dart',
    'Lose a scan exactly at the start of a shift',
    intervals.replaceFirst('!s.at.isBefore(start)', 's.at.isAfter(start)'),
    failure: 'ensures_failed',
  );

  final delivery = read('delivery.dart');
  check('delivery.dart', 'Original parcel timeline', delivery);
  check(
    'delivery.dart',
    'Drop a shipped parcel before filtering nulls',
    delivery.replaceFirst('=> Update(orderId, tracking),', '=> null,'),
    failure: 'mapping_failed',
  );

  final sales = read('collections.dart');
  check('collections.dart', 'Original sales report', sales);
  final swapped = sales
      .replaceFirst('whereType<Online>', 'whereType<Temporary>')
      .replaceFirst('whereType<InStore>', 'whereType<Online>')
      .replaceFirst('whereType<Temporary>', 'whereType<InStore>');
  final totalsOnly = swapped
      .split('\n')
      .where((line) => !line.contains('=> Revenue(channel:'))
      .join('\n');
  check(
    'collections.dart',
    'Swapped groups with only the total checked',
    totalsOnly,
  );
  check(
    'collections.dart',
    'Same swap with label rules',
    swapped,
    failure: 'mapping_failed',
  );
}
