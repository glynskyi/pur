import 'dart:io';

import 'package:pur/pur.dart';
import 'package:test/test.dart';

const _entry = 'order_bloc.dart';
const _action = 'submit_order.dart';
const _contract = 'order_repo.dart';
const _repo = 'data/cached_orders.dart';

void main() {
  final files = {
    for (final name in [_entry, _action, _contract, _repo])
      name: File('example/order_flow/lib/$name').readAsStringSync(),
  };

  ContractReport check({
    String root = _entry,
    Map<String, String> edits = const {},
  }) {
    final sources = {...files, ...edits};
    return checkContracts(
      sources[root]!,
      path: 'package:shop/$root',
      imports: {
        for (final e in sources.entries) 'package:shop/${e.key}': e.value,
      },
    );
  }

  void passes(ContractReport report) {
    expect(report.issues, isEmpty, reason: report.issues.join('\n'));
  }

  void fails(ContractReport report, String code) {
    expect(
      report.issues.map((i) => i.code),
      contains(code),
      reason: report.issues.join('\n'),
    );
    expect(report.sequenceProofs, isEmpty);
  }

  final entry = files[_entry]!, action = files[_action]!;
  final contract = files[_contract]!, repo = files[_repo]!;

  test('four libraries give a checked trace with its dispatch assumption', () {
    for (final path in files.keys) {
      passes(check(root: path));
    }
    final proof = check().sequenceProofs.single;
    expect(proof.declaration, 'OrderBloc.onConfirm');
    expect(proof.steps, [
      'emit(order)',
      'saved = await _api.send(account, order)',
      'await _cache.put(account, saved)',
    ]);
    final calls = proof.calls;
    expect(calls, hasLength(2));
    expect(calls.first.callee, 'SubmitOrder.run');
    expect(calls.first.callerUri, 'package:shop/order_bloc.dart');
    expect(calls.first.line, 15);
    expect(calls.last.via, 'OrderRepo.save');
    expect(calls.last.callee, 'CachedOrders.save');
    expect(calls.last.callerUri, calls.first.calleeUri);
    expect(calls.last.calleeUri, 'package:shop/$_repo');
    expect(proof.calls.clear, throwsUnsupportedError);
    expect(proof.steps.clear, throwsUnsupportedError);
    expect(proof.toJson()['steps'], proof.steps);
  });

  test('deep local edits fail at the call site with the nested cause', () {
    for (final (before, after) in [
      ('_cache.put(user, receipt)', '_cache.put(user, id)'),
      ('await _cache.put(user, receipt)', '_cache.put(user, receipt)'),
      ('final receipt =', 'var receipt ='),
      ('final receipt =', 'log(); final receipt ='),
      ('final receipt =', 'if (user < 0) return; final receipt ='),
    ]) {
      final result = check(edits: {_repo: repo.replaceFirst(before, after)});
      fails(result, 'unproved_callee');
      final issue = result.issues.single;
      expect(issue.path, 'package:shop/$_entry');
      expect(issue.message, contains('package:shop/$_repo:'));
      expect(issue.message, contains('package:shop/$_action:'));
    }
    passes(check());
  });

  test('locally consistent repository edits break the caller guarantee', () {
    for (final (before, after, step) in [
      ('_api.send(user, id)', '_api.send(id, user)', 2),
      ('await _cache.put(user,', 'await _cache.put(id,', 3),
      ('await _cache.put(', '_cache.put(', 3),
    ]) {
      final edits = {_repo: repo.replaceAll(before, after)};
      passes(check(root: _repo, edits: edits));
      passes(check(root: _contract, edits: edits));
      final report = check(edits: edits);
      fails(report, 'sequence_mismatch');
      expect(report.issues.single.message, contains('step $step'));
    }
  });

  test('interface binding requires the real owner, signature and concrete sequence', () {
    for (final changed in [
      repo.replaceFirst('implements OrderRepo', ''),
      repo.replaceFirst('int user, int id', 'int user, num id'),
      repo.replaceFirst('Future<void> save', 'Future<void> store'),
      repo.replaceFirst('/// @sequence', '// sequence'),
      repo.replaceFirst(
        "import '../order_repo.dart';",
        "import '../other.dart';",
      ),
    ]) {
      fails(
        check(edits: {_repo: changed, 'other.dart': contract}),
        'unproved_callee',
      );
    }
    for (final changed in [
      contract.replaceFirst('CachedOrders', 'Unknown'),
      contract.replaceFirst(_repo, 'missing.dart'),
      contract.replaceFirst('in ', 'via '),
    ]) {
      fails(
        check(root: _contract, edits: {_contract: changed}),
        'invalid_binding',
      );
      fails(check(edits: {_contract: changed}), 'unproved_callee');
    }
    fails(
      check(
        edits: {
          _contract: contract.replaceFirst('/// @sequence', '// sequence'),
        },
      ),
      'sequence_mismatch',
    );
    fails(check(edits: {_action: ''}), 'unproved_callee');
  });

  test('forwarding checks awaits, typed receivers and every argument', () {
    fails(
      check(edits: {_entry: entry.replaceAll('await _submit.', '_submit.')}),
      'sequence_failed',
    );
    fails(
      check(
        edits: {
          _entry: entry.replaceAll(
            '_submit.run(account, order',
            '_submit.run(order, account',
          ),
        },
      ),
      'sequence_mismatch',
    );
    fails(
      check(
        edits: {
          _entry: entry.replaceFirst(
            'run(account, order, emit)',
            'run(account, _, emit)',
          ),
        },
      ),
      'unproved_callee',
    );
    fails(
      check(edits: {_action: action.replaceAll('await _orders.', '_orders.')}),
      'unproved_callee',
    );
    fails(
      check(
        edits: {
          _action: action.replaceFirst('pending(id);', 'pending(owner);'),
        },
      ),
      'unproved_callee',
    );
    fails(
      check(
        edits: {
          _entry: entry.replaceFirst(
            'final SubmitOrder _submit',
            'final dynamic _submit',
          ),
        },
      ),
      'unproved_callee',
    );
  });

  test('an unrelated field cannot stand in for the caller parameter', () {
    final changed = repo
        .replaceFirst('final Api _api', 'final int account, final Api _api')
        .replaceAll('_api.send(user, id)', '_api.send(account, id)');
    passes(check(root: _repo, edits: {_repo: changed}));
    fails(check(edits: {_repo: changed}), 'unproved_callee');
  });

  test('substitution handles named arguments, prefixed types, late final and call tear-offs', () {
    final client = entry
        .replaceFirst(
          "import 'submit_order.dart';",
          "import 'submit_order.dart' as app;",
        )
        .replaceFirst(
          'OrderBloc(final SubmitOrder _submit) {',
          'OrderBloc { late final app.SubmitOrder _submit;',
        )
        .replaceAll(
          'run(account, order, emit)',
          'run(account, pending: emit.call, id: order)',
        )
        .replaceFirst('expanded emit(order)', 'expanded emit.call(order)');
    final run = action.replaceFirst(
      'int id, void Function(int) pending',
      '{required int id, required void Function(int) pending}',
    );
    passes(check(edits: {_entry: client, _action: run}));
  });

  test('each call gets fresh result slots', () {
    const client = """
import 'order_repo.dart';
/// @sequence await repo.save(a, b) -> await repo.save(b, a)
/// @sequence expanded x = await _api.send(a, b) -> await _cache.put(a, x)
/// -> y = await _api.send(b, a) -> await _cache.put(b, y)
Future<void> twice(OrderRepo repo, int a, int b) async {
  await repo.save(a, b);
  await repo.save(b, a);
}
""";
    passes(check(edits: {_entry: client}));
    fails(
      check(
        edits: {
          _entry: client
              .replaceFirst('put(b, y)', 'put(b, x)')
              .replaceFirst('y = await', 'await'),
        },
      ),
      'sequence_mismatch',
    );
  });

  test('recursive imports and sequences cannot provide a summary', () {
    final result = check(
      edits: {
        _entry: """
import 'next.dart';
/// @sequence await next(v)
/// @sequence expanded emit(v)
Future<void> start(int v) async { await next(v); }
""",
        'next.dart': """
import 'order_bloc.dart';
/// @sequence await start(value)
Future<void> next(int value) async { await start(value); }
""",
      },
    );
    fails(result, 'recursive_call');
  });
}
