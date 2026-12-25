// Exercises the published entry points like a downstream Dart app.
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  final root = Directory.systemTemp.createTempSync('contracts_consumer_');
  Future<String> run(List<String> args, {String? failure}) async {
    final result = await Process.run(
      Platform.resolvedExecutable,
      args,
      workingDirectory: root.path,
    );
    final log = '${result.stdout}${result.stderr}';
    final ok = failure == null
        ? result.exitCode == 0
        : result.exitCode != 0 && log.contains(failure);
    if (!ok) {
      throw StateError(
        'dart ${args.join(" ")} exited ${result.exitCode}\n$log',
      );
    }
    return result.stdout as String;
  }

  try {
    File('${root.path}/pubspec.yaml').writeAsStringSync('''
name: contracts_consumer
publish_to: none
environment:
  sdk: ^3.14.0
dev_dependencies:
  pur:
    path: ${jsonEncode(Directory.current.path)}
  test: ^1.29.0
  build_runner: ^2.16.2
  bloc: ^9.2.0
  bloc_concurrency: ^0.3.0
''');
    final source = File('${root.path}/lib/src/policy.dart')
      ..createSync(recursive: true);
    const valid = '''/// @ensures result >= 0
int floorAtZero(int x) => x < 0 ? 0 : x;
''';
    const build = ['run', 'build_runner', 'build'];
    const cli = ['run', 'pur', '--require-contracts'];
    await run(['pub', 'get', ...args]);
    await run(cli, failure: 'No contract');
    source.writeAsStringSync(valid);
    await run(cli);
    await run([...cli, '--check-lock'], failure: 'Run pur --write-lock first');
    final lock = File('${root.path}/pur.lock');
    lock.writeAsStringSync('unrelated contents');
    await run([...cli, '--write-lock'], failure: 'regular Pur lock file');
    if (lock.readAsStringSync() != 'unrelated contents') {
      throw StateError('The CLI overwrote a file owned by another tool.');
    }
    lock.deleteSync();
    await run([...cli, '--write-lock']);
    final baseline = lock.readAsStringSync();
    source.writeAsStringSync('');
    await run([...cli, '--write-lock'], failure: 'No contract');
    source.writeAsStringSync(valid.replaceFirst('>= 0', '> 0'));
    await run([...cli, '--write-lock'], failure: 'ensures_failed');
    if (lock.readAsStringSync() != baseline) {
      throw StateError('An empty or failing scan changed the baseline.');
    }
    source.writeAsStringSync('\n$valid');
    await run([...cli, '--check-lock']);
    source.writeAsStringSync(valid.replaceFirst('>= 0', '>= -1'));
    await run([...cli, '--check-lock'], failure: 'contract_removed');
    source.writeAsStringSync(valid);
    await run(build);
    source.writeAsStringSync(valid.replaceFirst('>= 0', '> 0'));
    final json = await run([...cli, '--json'], failure: 'ensures_failed');
    if (jsonDecode(json) case {
      'clauses': 1,
      'passed': false,
      'issues': [{'line': 1}],
    }) {
      stdout.writeln('The CLI found a failing contract in the consumer.');
    } else {
      throw StateError(json);
    }
    await run(build, failure: 'ensures_failed');
    source.writeAsStringSync(valid);
    await run(build);
    if (Directory('${root.path}/lib')
            .listSync(recursive: true)
            .whereType<File>()
            .length !=
        1) {
      throw StateError('The builder wrote to the source tree.');
    }
    stdout.writeln('Incremental build passed, failed and recovered.');

    const positive = '''
/// @ensures result == xs.where((x) => x > 0).length
int count(List<int> xs) {
  var n = 0;
  for (final x in xs) {
    if (x > 0) n++;
  }
  return n;
}
''';
    source.writeAsStringSync(
      positive.replaceFirst('if (x > 0)', 'if (x >= 0)'),
    );
    final generated = await run([
      ...cli,
      '--generate-regressions',
      '--json',
    ], failure: 'ensures_failed');
    if (jsonDecode(generated) case {
      'passed': false,
      'regressions': [String path],
      'skippedRegressions': [],
    }) {
      final command = ['test', '-r', 'expanded', path];
      await run(command, failure: 'Actual: <1>');
      source.writeAsStringSync(positive);
      await run([...cli, '--generate-regressions']);
      await run(command);
      stdout.writeln('Generated a failing test and replayed it after the fix.');
    } else {
      throw StateError(generated);
    }
    const pages = '''
/// @ensures result == [for (final x in xs) if (0 <= x && x < end) x + 1]
List<int> pages(List<int> xs, int end) =>
  xs.where((v) => v < end && v >= 0).map((w) => 1+w).toList();
''';
    source.writeAsStringSync(pages);
    final translated = await run([
      'run',
      'pur',
      '--translate=pages',
      'lib/src/policy.dart',
    ]);
    if (jsonDecode(translated) case {
      'mode': 'translation',
      'equation': {'source': 'p0', 'value': '(1 + element)'},
    }) {
      stdout.writeln('CLI derived the page projection.');
    } else {
      throw StateError(translated);
    }
    await run(cli);
    await run(build);
    source.writeAsStringSync(pages.replaceFirst('v >= 0', 'v > 0'));
    await run(build, failure: 'missing item');
    source.writeAsStringSync(pages);
    await run(build);
    final sorting = File('example/sorting.dart').readAsStringSync();
    source.writeAsStringSync(sorting);
    final checked = await run([...cli, '--write-lock', '--json']);
    if (jsonDecode(checked) case {
      'passed': true,
      'sortProofs': [
        {'rule': 'insertion', 'stable': true, 'usesSdkSort': false},
        {'rule': 'bubble', 'inPlace': true},
        {'rule': 'indexed', 'usesSdkSort': true},
      ],
    }) {
      stdout.writeln('The CLI explained three sorting proofs.');
    } else {
      throw StateError(checked);
    }
    await run(build);
    for (final (before, after, code) in [
      ('< priority(ticket)', '<= priority(ticket)', 'sort_stability'),
      ('times[j + 1] = t;', 'times[j + 1] = times[j];', 'sort_permutation'),
      (r'a.$1.compareTo(b.$1)', r'b.$1.compareTo(a.$1)', 'stability_unproved'),
    ]) {
      source.writeAsStringSync(sorting.replaceFirst(before, after));
      await run([...cli, '--check-lock'], failure: code);
      await run(build, failure: code);
    }
    source.writeAsStringSync(sorting);
    await run([...cli, '--check-lock']);
    await run(build);
    stdout.writeln(
      'The CLI and builder rejected three broken sorts and recovered.',
    );

    final loops = File('example/invariants.dart').readAsStringSync();
    source.writeAsStringSync(loops);
    final induction = await run([...cli, '--write-lock', '--json']);
    if (jsonDecode(induction) case {
      'passed': true,
      'loopProofs': [
        {'declaration': 'transfer', 'inferred': false},
        {'declaration': 'firstAbove', 'inferred': true},
        {'declaration': 'sameStops', 'inferred': true},
      ],
    }) {
      stdout.writeln('The CLI explained three inductive proofs.');
    } else {
      throw StateError(induction);
    }
    await run(build);
    for (final (before, after, code) in [
      ('remaining--;\n    moved++;', 'continue;', 'no_progress'),
      ('i < samples.length', 'i <= samples.length', 'index_out_of_bounds'),
      (' || left.name != right.name', '', 'invariant_step'),
    ]) {
      source.writeAsStringSync(loops.replaceFirst(before, after));
      await run([...cli, '--check-lock'], failure: code);
      await run(build, failure: code);
    }
    source.writeAsStringSync(
      loops.replaceFirst(
        '// @decreases remaining',
        '// @decreases remaining + 1',
      ),
    );
    await run([...cli, '--check-lock'], failure: 'contract_removed');
    source.writeAsStringSync(loops);
    await run([...cli, '--check-lock']);
    await run(build);
    stdout.writeln(
      'The CLI and builder rejected three broken loops and recovered.',
    );

    final lists = File('example/list_state.dart').readAsStringSync();
    source.writeAsStringSync(lists);
    final state = await run([...cli, '--write-lock', '--json']);
    if (jsonDecode(state) case {
      'passed': true,
      'listProofs': [
        {'declaration': 'swap', 'permutation': true, 'requiresGrowable': false},
        {'declaration': 'reverse', 'permutation': true},
        {'declaration': 'incrementAll', 'permutation': false},
        {'declaration': 'move', 'permutation': true, 'requiresGrowable': true},
      ],
    }) {
      stdout.writeln('The CLI reported snapshot and permutation proofs.');
    } else {
      throw StateError(state);
    }
    await run(build);
    for (final (before, after, code) in [
      ('xs[hi] = saved;', 'xs[hi] = xs[lo];', 'list_permutation'),
      ('xs.insert(to,', 'xs.insert(xs.length,', 'index_out_of_bounds'),
      ('xs.removeAt(from)', 'xs.removeAt(to)', 'unproved_exit'),
    ]) {
      source.writeAsStringSync(lists.replaceFirst(before, after));
      await run([...cli, '--check-lock'], failure: code);
      await run(build, failure: code);
    }
    source.writeAsStringSync(lists);
    await run([...cli, '--check-lock']);
    await run(build);
    stdout.writeln(
      'Three list edits failed the CLI and builder, then recovered.',
    );

    final helpers = File('example/checked_calls.dart').readAsStringSync();
    source.writeAsStringSync(helpers);
    final calls = await run([...cli, '--modular', '--write-lock', '--json']);
    if (jsonDecode(calls) case {
      'passed': true,
      'callProofs': [
        {'caller': 'prioritizeLate', 'callee': 'firstLate', 'ensures': 3},
        {'caller': 'prioritizeLate', 'callee': 'promote', 'requires': 1},
      ],
    }) {
      stdout.writeln('The CLI reported both verified calls.');
    } else {
      throw StateError(calls);
    }
    await run(build);
    final report = File(
      '${root.path}/.dart_tool/build/generated/contracts_consumer/lib/src/policy.pur.json',
    );
    if (jsonDecode(report.readAsStringSync()) case {
      'callProofs': [{'callee': 'firstLate'}, {'callee': 'promote'}],
    }) {
      stdout.writeln('The builder reported the same calls.');
    } else {
      throw StateError('Expected call evidence in ${report.path}.');
    }
    for (final (before, after, code) in [
      ('if (index == -1) return false;', '', 'requires_failed'),
      ('/// @ensures originalIndex(items[0]) == from', '', 'unproved_exit'),
      (
        'items.insert(0, items.removeAt(from));',
        'items.removeAt(from);',
        'unproved_callee',
      ),
    ]) {
      source.writeAsStringSync(helpers.replaceFirst(before, after));
      await run([...cli, '--check-lock'], failure: code);
      await run(build, failure: code);
    }
    source.writeAsStringSync(helpers);
    await run([...cli, '--check-lock']);
    await run(build);
    stdout.writeln(
      'The CLI and builder rejected three broken call chains and recovered.',
    );

    final tracking = File('example/events.dart').readAsStringSync();
    source.writeAsStringSync(tracking);
    await run([...cli, '--write-lock']);
    await run(build);
    for (final (edit, code) in [
      (
        tracking.replaceFirst(
          'if (request == _revision) emit(TrackingFailed(error));',
          'emit(TrackingFailed(error));',
        ),
        'stale_emit',
      ),
      (
        tracking.replaceFirst(
          'final matches =',
          'if (event.query.isEmpty) return; final matches =',
        ),
        'cancelled_request',
      ),
    ]) {
      source.writeAsStringSync(edit);
      await run([...cli, '--check-lock'], failure: code);
      await run(build, failure: code);
      source.writeAsStringSync(tracking);
      await run(build);
    }
    stdout.writeln('The CLI and builder rejected both request races.');

    final shelf = File('example/cache.dart').readAsStringSync();
    source.writeAsStringSync(shelf);
    await run([...cli, '--write-lock']);
    await run(build);
    for (final (edit, code) in [
      (
        shelf.replaceFirst("store.get('saved/", "store.get('old/"),
        'key_mismatch',
      ),
      (
        shelf.replaceFirst(
          'final accepted = await store.put(key, articles);',
          'store.put(key, articles); final accepted = true;',
        ),
        'awaits_failed',
      ),
      (
        shelf.replaceFirst('return article;', 'return old.first;'),
        'argument_mismatch',
      ),
      (
        shelf.replaceFirst(
          '[...old.where((a) => a.id != id), article]',
          'old.map((a) => a.id == id ? article : a).toList()',
        ),
        'argument_mismatch',
      ),
    ]) {
      source.writeAsStringSync(edit);
      await run([...cli, '--check-lock'], failure: code);
      await run(build, failure: code);
    }
    source.writeAsStringSync(shelf);
    await run([...cli, '--check-lock']);
    await run(build);
    stdout.writeln(
      'All four cache edits failed the CLI and builder, then recovered.',
    );

    const flow = '''/// @sequence saved = await submit(input)
/// -> await store(saved)
Future<void> save(String input, Future<String> Function(String) submit,
    Future<void> Function(String) store) async {
  final response = await submit(input);
  await store(response);
}
''';
    source.writeAsStringSync(flow);
    await run([...cli, '--write-lock']);
    await run(build);
    source.writeAsStringSync(
      flow.replaceFirst('store(response)', 'store(input)'),
    );
    await run([...cli, '--check-lock'], failure: 'argument_mismatch');
    await run(build, failure: 'argument_mismatch');
    source.writeAsStringSync(flow.replaceFirst('store(saved)', 'store(_)'));
    await run([...cli, '--check-lock'], failure: 'invalid_contract');
    source.writeAsStringSync(
      flow.replaceFirst('store(saved)', 'store((saved))'),
    );
    await run([...cli, '--check-lock'], failure: 'contract_removed');
    source.writeAsStringSync(flow);
    await run(build);
    stdout.writeln('The CLI and builder rejected a stale write.');

    const models = '''class Item(final int amount);
class Row(final int id, final int total);
''';
    final modelFile = File('${root.path}/lib/models.dart')
      ..writeAsStringSync(models);
    const projection = """import 'package:contracts_consumer/models.dart';
/// @ensures result.length == items.length
/// @ensures result.sum(total) == items.sum(amount)
List<Row> project(List<Item> items) => items.map((item) => Row(1, item.amount)).toList();
""";
    source.writeAsStringSync(projection);
    await run([...cli, '--write-lock']);
    await run(build);
    // Only the imported declaration changes. A cached report is now stale.
    modelFile.writeAsStringSync(
      models.replaceFirst('int id, final int total', 'int total, final int id'),
    );
    await run([...cli, '--check-lock'], failure: 'ensures_failed');
    await run(build, failure: 'ensures_failed');
    modelFile.writeAsStringSync(models);
    await run(build);
    source.writeAsStringSync(
      projection.replaceFirst('package:contracts_consumer/', '../'),
    );
    await run([...cli, '--check-lock']);
    await run(build);
    stdout.writeln('A model-only edit invalidated the dependent total.');

    const mapper = '''sealed class Event();
class Parcel(final int id) extends Event;
class Entry(final int id);
Entry? toEntry(Event event) => switch (event) {
  Parcel(:final id) => Entry(id),
};
''';
    const events = """import '../models.dart';
/// @ensures case Parcel() => Entry(id)
List<Entry> entries(List<Event> items) => items.map(toEntry).nonNulls.toList();
""";
    modelFile.writeAsStringSync(mapper);
    source.writeAsStringSync(events);
    await run([...cli, '--write-lock']);
    await run(build);
    modelFile.writeAsStringSync(mapper.replaceFirst('=> Entry(id)', '=> null'));
    await run([...cli, '--check-lock'], failure: 'models.dart:');
    await run(build, failure: 'mapping_failed');
    modelFile.writeAsStringSync(mapper);
    await run(build);
    stdout.writeln(
      'A mapper-only edit dropped an item and failed both checks.',
    );

    const operation = """import '../models.dart';
/// @ensures calls(action) == items.length
void process(List<int> items, void Function(int) action) {
  applyEach(items,action);
}
""";
    const implementation = '''
void applyEach(List<int> rows, void Function(int) f) {
  if (rows.isEmpty) return;
  for (final row in rows) f(row);
}
''';
    source.writeAsStringSync(operation);
    modelFile.writeAsStringSync(implementation);
    await run([...cli, '--write-lock']);
    await run(build);
    modelFile.writeAsStringSync(
      implementation.replaceFirst('rows.isEmpty', 'rows.length < 2'),
    );
    await run([...cli, '--check-lock'], failure: 'call_count_failed');
    await run(build, failure: 'call_count_failed');
    modelFile.writeAsStringSync(implementation);
    await run(build);
    stdout.writeln('Changing only the callback helper invalidated its caller.');

    const stamp = 'class Scan(final DateTime at);';
    const interval = """import '../models.dart';
/// @ensures result == scans.where((s) => start <= s.at && s.at < end)
List<Scan> select(List<Scan> scans, DateTime start, DateTime end) =>
    scans.where((x) => !x.at.isBefore(start) && x.at.isBefore(end)).toList();
""";
    modelFile.writeAsStringSync(stamp);
    source.writeAsStringSync(interval);
    await run([...cli, '--write-lock']);
    await run(build);
    source.writeAsStringSync(
      interval.replaceFirst('!x.at.isBefore(start)', 'x.at.isAfter(start)'),
    );
    await run([...cli, '--json', '--check-lock'], failure: 'x.at == start');
    await run(build, failure: 'ensures_failed');
    source.writeAsStringSync(interval);
    await run(build);
    modelFile.writeAsStringSync(stamp.replaceFirst('DateTime', 'Object'));
    await run(cli, failure: 'unsupported');
    await run(build, failure: 'unsupported');
    modelFile.writeAsStringSync(stamp);
    await run(build);
    stdout.writeln(
      'Both checks detected a missed boundary and a changed field type.',
    );

    final sales = File('example/collections.dart').readAsStringSync();
    source.writeAsStringSync(sales);
    await run([...cli, '--write-lock']);
    await run(build);
    final swapped = sales
        .replaceFirst('whereType<Online>', 'whereType<Temporary>')
        .replaceFirst('whereType<InStore>', 'whereType<Online>')
        .replaceFirst('whereType<Temporary>', 'whereType<InStore>');
    source.writeAsStringSync(swapped);
    await run([...cli, '--check-lock'], failure: 'mapping_failed');
    await run(build, failure: 'mapping_failed');
    source.writeAsStringSync(sales);
    await run(build);
    stdout.writeln('Swapping two labels failed the CLI and the build.');

    if (Platform.environment['SMTLIB_REQUIRE_SOLVERS'] == '1') {
      const product = '''/// @requires a >= 0 && a <= 100 && b >= 0 && b <= 100
/// @ensures result == a * b
int total(int a,int b)=>a*b;
''';
      source.writeAsStringSync(product);
      await run(cli, failure: 'unsupported');
      File('${root.path}/build.yaml').writeAsStringSync(r'''targets:
  $default:
    builders:
      pur:
        options:
          solver: z3
''');
      await run([...cli, '--solver=cvc5', '--write-lock']);
      await run([...cli, '--solver=auto', '--check-lock']);
      await run(build);
      source.writeAsStringSync(product.replaceFirst('=>a*b', '=>a*a'));
      await run(build, failure: 'ensures_failed');
      source.writeAsStringSync(product);
      await run(build);
      stdout.writeln(
        'SMT checks passed, failed and recovered in the consumer.',
      );
    }

    // Editing a grandchild should invalidate the entry point even when
    // the grandchild's new implementation satisfies its own new contract.
    final chain = Directory('${root.path}/lib/chain');
    for (final name in [
      'order_bloc.dart',
      'submit_order.dart',
      'order_repo.dart',
      'data/cached_orders.dart',
    ]) {
      final target = File('${chain.path}/$name')..createSync(recursive: true);
      File('example/order_flow/lib/$name').copySync(target.path);
    }
    void requireChain(String json) {
      if (jsonDecode(json) case {
        'sequenceProofs': [{'calls': [_, {'via': 'OrderRepo.save'}]}],
      }) {
        return;
      }
      throw StateError('Missing checked interface call in $json');
    }

    const entry = 'lib/chain/order_bloc.dart';
    const impl = 'lib/chain/data/cached_orders.dart';
    final evidence = File(
      '${root.path}/.dart_tool/build/generated/contracts_consumer/lib/chain/order_bloc.pur.json',
    );
    requireChain(await run([...cli, '--json', entry]));
    await run(build);
    requireChain(evidence.readAsStringSync());
    final repository = File('${root.path}/$impl');
    final original = repository.readAsStringSync();
    repository.writeAsStringSync(
      original.replaceAll('_api.send(user, id)', '_api.send(id, user)'),
    );
    await run([...cli, impl]);
    await run([...cli, entry], failure: 'sequence_mismatch');
    await run(build, failure: 'sequence_mismatch');
    repository.writeAsStringSync(original);
    await run(build);
    requireChain(evidence.readAsStringSync());
    stdout.writeln('Transitive edits invalidated the CLI and the build.');

    // Catching an error and returning an empty list in a use case can
    // change the BLoC outcome without touching its own source file.
    for (final name in [
      'inventory',
      'load_products',
      'catalog',
      'live_catalog',
    ]) {
      File('example/catalog/lib/$name.dart')
          .copySync('${root.path}/lib/$name.dart');
    }
    void requireFailures(String json) {
      if (jsonDecode(json) case {
        'failureProofs': [
          {
            'outcome': 'emit(Failed(error))',
            'calls': [_, {'via': 'Catalog.products'}],
            'skipped': ['emit'],
          },
          {'outcome': 'return Failed(error)'},
        ],
      }) {
        return;
      }
      throw StateError('Expected a checked failure trace for each caller.');
    }

    const inventory = 'lib/inventory.dart';
    final inventoryReport = File(
      '${root.path}/.dart_tool/build/generated/contracts_consumer/lib/inventory.pur.json',
    );
    requireFailures(await run([...cli, '--json', inventory]));
    await run(build);
    requireFailures(inventoryReport.readAsStringSync());
    final useCase = File('${root.path}/lib/load_products.dart');
    final forwarding = useCase.readAsStringSync();
    useCase.writeAsStringSync(
      forwarding
          .replaceFirst('@sequence return', '@sequence try return')
          .replaceFirst(
            'return await _catalog.products(store);',
            'try { return await _catalog.products(store); } catch (_) { return []; }',
          ),
    );
    await run([...cli, 'lib/load_products.dart']);
    await run([...cli, inventory], failure: 'intercepted_error');
    await run(build, failure: 'intercepted_error');
    useCase.writeAsStringSync(forwarding);
    await run(build);
    requireFailures(inventoryReport.readAsStringSync());
    stdout.writeln('Both callers rejected a swallowed error and recovered.');

    // The extension itself carries no annotation. Its body still needs to
    // invalidate both callers through the repository and use case.
    final confirmation = Directory('${root.path}/lib/confirmation')
      ..createSync();
    for (final name in ['workflow', 'submit', 'repository', 'response']) {
      File('example/confirmation/lib/$name.dart')
          .copySync('${confirmation.path}/$name.dart');
    }
    void requireSuccesses(String json) {
      if (jsonDecode(json) case {
        'successProofs': [
          {
            'outcome': 'emit Saved',
            'via': 'CheckedResponse.checked',
            'checks': [
              {'uri': 'package:contracts_consumer/confirmation/response.dart'},
              _,
              _,
            ],
            'calls': [_, {'via': 'Repository.save'}],
          },
          {'outcome': 'return Saved'},
        ],
      }) {
        return;
      }
      throw StateError('Expected reply checks for both adapters.');
    }

    const workflow = 'lib/confirmation/workflow.dart';
    final confirmationReport = File(
      '${root.path}/.dart_tool/build/generated/contracts_consumer/lib/confirmation/workflow.pur.json',
    );
    requireSuccesses(await run([...cli, '--json', workflow]));
    await run(build);
    requireSuccesses(confirmationReport.readAsStringSync());
    final getter = File('${confirmation.path}/response.dart');
    final withCheck = getter.readAsStringSync();
    getter.writeAsStringSync(
      withCheck.replaceFirst('if (error != null) throw error!;', ''),
    );
    await run([...cli, workflow], failure: 'success_unproved');
    await run(build, failure: 'success_unproved');
    getter.writeAsStringSync(withCheck);
    await run(build);
    requireSuccesses(confirmationReport.readAsStringSync());
    stdout.writeln(
      'A getter edit invalidated both success proofs and recovered.',
    );
  } finally {
    root.deleteSync(recursive: true);
  }
}
