import 'dart:convert';
import 'dart:io';

import 'package:pur/pur.dart';
import 'package:test/test.dart';

const guarded = '''
/// @sequence try await api.save(id) -> emit(Saved(id))
/// @success Saved from api.save when !reply.hasError && reply.accepted
Future<void> save(int id, void Function(Object) emit) async {
  try {
    final r = await api.save(id);
    if (r.hasError || !r.accepted) throw StateError('rejected');
    emit(Saved(id));
  } catch (e) {
    emit(Failed(e));
  }
}
''';

const guard = "if (r.hasError || !r.accepted) throw StateError('rejected');";

void main() {
  void passes(ContractReport report, [int count = 1]) {
    expect(report.issues, isEmpty, reason: report.issues.join('\n'));
    expect(report.successProofs, hasLength(count));
  }

  void fails(ContractReport report, [String? code]) {
    expect(report.passed, isFalse);
    if (code != null) {
      expect(
        report.issues.map((i) => i.code),
        contains(code),
        reason: report.issues.join('\n'),
      );
    }
    expect(report.successProofs, isEmpty);
  }

  ContractReport direct(String checks) =>
      checkContracts(guarded.replaceFirst(guard, checks));

  test('the checker agrees with every concrete pair of Boolean flags', () {
    final inputs = [
      for (final a in [false, true])
        for (final b in [false, true]) (a, b),
    ];
    final terms = <String, bool Function(bool, bool)>{
      'a': (a, b) => a,
      '!a': (a, b) => !a,
      'b': (a, b) => b,
      '!b': (a, b) => !b,
    };
    for (final (left, p) in terms.entries.map((e) => (e.key, e.value))) {
      for (final (right, q) in terms.entries.map((e) => (e.key, e.value))) {
        for (final and in [false, true]) {
          final condition = '$left ${and ? '&&' : '||'} $right';
          final code = condition
              .replaceAll('a', 'r.hasError')
              .replaceAll('b', 'r.accepted');
          final valid = inputs.where((pair) {
            final (a, b) = pair;
            return !(and ? p(a, b) && q(a, b) : p(a, b) || q(a, b));
          });
          final report = direct('if ($code) throw Denied();');
          final expected =
              valid.isNotEmpty && valid.every((pair) => !pair.$1 && pair.$2);
          expect(report.passed, expected, reason: '$code ${report.issues}');
          if (valid.isEmpty) {
            expect(report.issues.single.code, 'success_unreachable');
          }
        }
      }
    }
  });

  test(
    'boolean combinations are checked as implications, independently of names',
    () {
      passes(checkContracts(guarded));
      passes(direct('if (!(!r.hasError && r.accepted)) { throw Denied(); }'));
      passes(
        direct(
          'if (r.hasError) throw Error(); if (true != r.accepted) throw Denied();',
        ),
      );
      passes(
        direct('if (r.hasError || !r.accepted || !r.reviewed) throw Denied();'),
      );
      passes(
        checkContracts(
          guarded
              .replaceAll('r.', 'receipt.')
              .replaceFirst('final r =', 'final receipt ='),
        ),
      );
      for (final checks in [
        '',
        'r.accepted;',
        'if (r.hasError) throw Error();',
        'if (r.hasError && !r.accepted) throw Error();',
        'if (!r.hasError || r.accepted) throw Error();',
        'if (r.hasError || !r.queued) throw Error();',
      ]) {
        fails(direct(checks), 'success_unproved');
      }
      final issue = direct('if (r.hasError) throw Error();').issues.single;
      expect(issue.message, contains('reply.accepted=false'));
      expect(issue.message, contains('reply.hasError=false'));
    },
  );

  test('status ranges, nullable codes and an exact off-by-one reply', () {
    final ranged = guarded.replaceFirst(
      '!reply.hasError && reply.accepted',
      '200 <= reply.status && reply.status < 300 && reply.accepted',
    );
    ContractReport status(String condition) => checkContracts(
      ranged.replaceFirst(
        'r.hasError || !r.accepted',
        '($condition) || r.accepted != true',
      ),
    );
    passes(status('r.status < 200 || r.status > 299'));
    passes(status('201 != r.status'));
    passes(status('r.status != 202 && r.status != 204'));
    final broken = status('r.status < 200 || r.status > 300');
    fails(broken, 'success_unproved');
    final issue = broken.issues.single;
    expect(issue.reply, {'reply.status': '300', 'reply.accepted': 'true'});
    expect(issue.toJson()['reply'], issue.reply);
    expect(issue.reply!.clear, throwsUnsupportedError);
    fails(status('r.status == 500'), 'success_unproved');
    fails(status('!r.status'), 'invalid_contract');
    fails(
      status('r.status == null || r.status != 200 || r.status == 200'),
      'success_unreachable',
    );
  });

  test('a nullable flag that is not false can still be null', () {
    final weak = direct(
      'if (r.hasError || r.accepted == false) throw Error();',
    );
    fails(weak, 'success_unproved');
    expect(weak.issues.single.message, contains('reply.accepted=null'));
    passes(
      direct(
        'if (r.hasError || r.accepted == null || r.accepted == false) throw Error();',
      ),
    );
    passes(direct('if (r.hasError || r.accepted != true) throw Error();'));
  });

  test(
    'unreachable, tautological and malformed success claims are rejected',
    () {
      fails(
        direct(
          'if (r.accepted) throw Error(); if (!r.accepted) throw Error();',
        ),
        'success_unreachable',
      );
      for (final text in [
        'Saved',
        'Saved from api.save',
        'Saved from api.save when true',
        'Saved from api.save when r.accepted',
        'Saved from api.save when reply.checked()',
        'Saved from api.save when reply.data == null || reply.data != null',
        'Saved from api.save when reply.ok; return true',
      ]) {
        fails(
          checkContracts(
            guarded.replaceFirst(RegExp(r'@success .*'), '@success $text'),
          ),
          'invalid_contract',
        );
      }
      fails(
        checkContracts(
          '// @success Saved from api.save when reply.ok\nvoid f() {}',
        ),
        'unattached',
      );
      expect(checkContracts("const text = '/// @success';").clauses, 0);
    },
  );

  test(
    'an awaited reply may be validated after identity-preserving forwarding',
    () {
      const source = '''
/// @sequence return await api.save(id)
Future<Reply> forward(int id) async { return await api.save(id); }
/// @sequence await forward(id) -> emit(Saved(id))
/// @success Saved from api.save when reply.accepted
Future<void> save(int id) async {
  final answer = await forward(id);
  if (!answer.accepted) throw Denied();
  emit(Saved(id));
}
''';
      passes(checkContracts(source));
      final captured = source
          .replaceFirst(
            'return await api.save(id)',
            'x = await api.save(id) -> return x',
          )
          .replaceFirst(
            'return await api.save(id);',
            'final raw = await api.save(id); return raw;',
          );
      passes(checkContracts(captured));
      fails(
        checkContracts(captured.replaceFirst('return raw;', 'return cached;')),
        'unproved_callee',
      );
      fails(
        checkContracts(captured.replaceFirst('!answer.', '!stale.')),
        'success_guard',
      );
      fails(
        checkContracts(captured.replaceFirst('final answer', 'var answer')),
      );
    },
  );

  test('only the selected response can justify the guard', () {
    final two = guarded
        .replaceFirst(
          'try await api.save',
          'try await api.read(id) -> await api.save',
        )
        .replaceFirst('final r =', 'final old = await api.read(id); final r =');
    passes(checkContracts(two));
    fails(
      checkContracts(two.replaceFirst('!r.accepted', '!old.accepted')),
      'success_guard',
    );
    fails(
      checkContracts(two.replaceAll('api.read', 'api.save')),
      'success_source',
    );
    fails(
      checkContracts(guarded.replaceFirst('from api.save', 'from api.read')),
      'success_source',
    );
    fails(
      checkContracts(
        guarded
            .replaceAll('await api.save', 'api.save')
            .replaceFirst('final r = ', '')
            .replaceFirst(guard, ''),
      ),
      'success_source',
    );
  });

  test('catch, callback, duplicate, early or indirect success cannot bypass the check', () {
    for (final action in [
      'emit(const Saved(1));',
      'emit.call(Saved(id));',
      'emit(cached);',
      'emit(restore());',
      'emit.call(other);',
      'deliver(emit);',
      'final s = Saved(id); emit(s);',
      'later(() => emit(Saved(id)));',
    ]) {
      fails(
        checkContracts(guarded.replaceFirst('emit(Failed(e));', action)),
        'success_outcome',
      );
    }
    fails(
      checkContracts(
        guarded
            .replaceFirst('try await', 'try emit(Saved(id)) -> await')
            .replaceFirst('final r =', 'emit(Saved(id)); final r ='),
      ),
      'success_outcome',
    );
    fails(
      checkContracts(
        guarded
            .replaceFirst(guard, '')
            .replaceFirst('emit(Saved(id));', 'emit(Saved(id)); $guard'),
      ),
      'success_outcome',
    );
    fails(
      checkContracts(guarded.replaceFirst('@success Saved', '@success Failed')),
      'success_outcome',
    );
  });

  test('direct non-null check, alias and compound condition', () {
    final data = guarded.replaceFirst(
      'reply.accepted',
      'reply.data != null && reply.data.ok',
    );
    passes(
      checkContracts(
        data.replaceFirst(guard, '''
    final receipt = r.data!;
    if (r.hasError || !receipt.ok) throw Denied();'''),
      ),
    );
    passes(
      checkContracts(
        data.replaceFirst(guard, '''
    final receipt = r.data;
    if (receipt == null || r.hasError || !receipt.ok) throw Denied();'''),
      ),
    );
    fails(
      checkContracts(
        data.replaceFirst(guard, '''
    final receipt = r.data;
    if (r.hasError || !receipt.ok) throw Denied();'''),
      ),
      'success_unproved',
    );
  });

  test('other statements cannot be smuggled in as a validation', () {
    for (final checks in [
      'if (r.hasError) return;',
      'if (r.hasError) { log(); throw Error(); }',
      'if (r.hasError || !r.accepted) throw Error(); else log();',
      'if (r.hasError || !r.accepted) { print(r); }',
      'if (r.hasError || !r.accepted) throw Error(); r.accepted = false;',
      'if (r.hasError || !r.accepted) throw Error(); await refresh();',
      'assert(!r.hasError && r.accepted);',
    ]) {
      fails(direct(checks));
    }
  });

  String fixture(String name) =>
      File('example/confirmation/lib/$name.dart').readAsStringSync();
  final workflow = fixture('workflow'), repository = fixture('repository');
  final submit = fixture('submit'), response = fixture('response');
  ContractReport check({
    String? entry,
    String? repo,
    String? getter,
    String? useCase,
  }) => checkContracts(
    entry ?? workflow,
    path: 'package:confirmation/workflow.dart',
    imports: {
      'repository.dart': repo ?? repository,
      'submit.dart': useCase ?? submit,
      'response.dart': getter ?? response,
    },
  );

  test(
    'the sample drives two adapters through five outcomes at runtime',
    () async {
      final run = await Process.run(Platform.resolvedExecutable, [
        'example/confirmation/lib/main.dart',
      ]);
      expect(run.exitCode, 0, reason: run.stderr.toString());
      final output = run.stdout.toString();
      expect('-> Failed'.allMatches(output), hasLength(4));
      expect('-> Saved'.allMatches(output), hasLength(1));
    },
  );

  test(
    'BLoC and Result proofs include getter evidence, dispatch and provenance',
    () {
      final report = check();
      passes(report, 2);
      expect(report.failureProofs, hasLength(2));
      final proofs = report.successProofs;
      expect(proofs.map((p) => p.outcome), ['emit Saved', 'return Saved']);
      final p = proofs.first;
      expect(p.source, '_api.send');
      expect(p.sourceUri, 'package:confirmation/repository.dart');
      expect(p.calls.map((c) => c.callee), [
        'Submit.run',
        'RemoteRepository.save',
      ]);
      expect(p.calls.last.via, 'Repository.save');
      expect(p.via, 'CheckedResponse.checked');
      expect(p.checks, hasLength(3));
      expect(p.checks.first.uri, 'package:confirmation/response.dart');
      expect(p.checks.last.uri, p.sourceUri);
      expect(p.checks.last.line, greaterThan(p.sourceLine));
      expect(jsonEncode(p), contains('reply.data != null'));
      expect(p.checks.clear, throwsUnsupportedError);
      expect(p.calls.clear, throwsUnsupportedError);
      expect(proofs.clear, throwsUnsupportedError);
    },
  );

  test('successful await and payload parsing alone are insufficient', () {
    final ignored = repository.replaceFirst(
      "if (!receipt.accepted) throw StateError('Save declined');",
      '',
    );
    final r = check(repo: ignored);
    fails(r, 'success_unproved');
    expect(r.issues, hasLength(2));
    expect(r.failureProofs, hasLength(2));
    expect(r.issues.first.message, contains('reply.data.accepted=false'));
    fails(
      check(
        repo: repository.replaceFirst(
          'final receipt = response.checked;',
          'final receipt = response.data!;',
        ),
      ),
      'success_getter',
    );
    fails(
      check(
        repo: repository.replaceFirst('!receipt.accepted', 'receipt.accepted'),
      ),
      'success_unproved',
    );
    fails(
      check(
        repo: repository.replaceFirst('await _api.send(id);', '_api.send(id);'),
      ),
      'unproved_callee',
    );
    fails(
      check(
        repo: repository.replaceFirst(
          RegExp(r'final response = await[^}]+'),
          '',
        ),
      ),
      'unproved_callee',
    );
  });

  test('getter proof follows the actual import, guard, non-null assertion and returned field', () {
    for (final changed in [
      response.replaceFirst('if (error != null) throw error!;', ''),
      response.replaceFirst('!= null', '== null'),
      response.replaceFirst('return data!', 'return data'),
      response.replaceFirst('return data!', 'return stale!'),
    ]) {
      fails(check(getter: changed), 'success_unproved');
    }
    for (final changed in [
      '',
      response.replaceFirst('extension CheckedResponse', 'extension Other'),
      response.replaceFirst('return data!', 'return cached()'),
      response.replaceFirst(
        'if (error != null) throw error!;',
        'if (error != null) return fallback;',
      ),
      response.replaceFirst(
        'Receipt get checked',
        'static Receipt get checked',
      ),
    ]) {
      fails(check(getter: changed), 'success_getter');
    }
    fails(
      check(repo: repository.replaceFirst("import 'response.dart';", '')),
      'success_getter',
    );
  });

  test('inline getter is checked only if evaluation is guaranteed', () {
    final inline = repository.replaceFirst(
      'final receipt = response.checked;\n    if (!receipt.accepted)',
      'if (!response.checked.accepted)',
    );
    expect(inline, isNot(repository));
    passes(check(repo: inline), 2);
    fails(
      check(
        repo: inline.replaceFirst(
          '!response.checked.accepted',
          'response.flag && !response.checked.accepted',
        ),
      ),
      'success_guard',
    );
    fails(
      check(
        repo: inline.replaceFirst(
          '!response.checked.accepted',
          '!response.checked.accepted && response.flag',
        ),
      ),
      'success_unproved',
    );
  });

  test('a nested handler cannot erase rejection', () {
    final swallow = submit
        .replaceFirst('@sequence await', '@sequence try await')
        .replaceFirst(
          'await _repo.save(id);',
          'try { await _repo.save(id); } catch (_) {}',
        );
    fails(check(useCase: swallow), 'unproved_callee');
    passes(
      check(
        useCase: swallow.replaceFirst('catch (_) {}', 'catch (_) { rethrow; }'),
      ),
      2,
    );
    final bad = check(
      entry: workflow.replaceFirst('return Failed(e);', 'return Saved(id);'),
    );
    expect(bad.issues.map((i) => i.code), contains('success_outcome'));
    expect(bad.successProofs.single.outcome, 'emit Saved');
  });

  test('constructor arguments remain checked through a nested request', () {
    final req = repository.replaceAll(
      '_api.send(id)',
      '_api.send(Options(input: Request(key: id)))',
    );
    passes(check(repo: req), 2);
    fails(
      check(repo: req.replaceFirst('key: id)));', 'key: previous)));')),
      'unproved_callee',
    );
    fails(
      check(repo: req.replaceAll('key: id', 'key: previous')),
      'unproved_callee',
    );
  });
}
