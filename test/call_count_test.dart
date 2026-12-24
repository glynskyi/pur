import 'package:pur/pur.dart';
import 'package:test/test.dart';

const forwarded = '''
import 'worker.dart';
extension Apply<T> on Iterable<T> {
  /// @ensures calls(action) == length
  List<T> visit(void Function(T) action) {
    final copy = toList();
    process(action, copy);
    return copy;
  }
}
''';

const worker = '''
void process<T>(void Function(T) f, List<T> rows) {
  if (rows.length <= 1) {
    if (!rows.isEmpty) f.call(rows.first);
    return;
  }
  final xs = rows.toList(growable:false);
  for (final item in xs) { f(item); }
}''';

const brokenWorker = '''
void process<T>(void Function(T) f, List<T> rows) {
  if (rows.length < 2) return;
  final keys = [for (final item in rows) f(item)];
}''';

const save = '''
class Save(final Repo repository) {
  /// @ensures calls(repository.save) == 1
  /// @ensures calls(analytics.track) <= 1
  Future<void> run(Analytics analytics, bool enabled) async {
    await repository.save();
    if (!enabled) return;
    analytics.track();
  }
}''';

void main() {
  test('tracks copied lengths through a direct import and one helper', () {
    for (final src in [
      worker,
      worker.replaceFirst(
        'for (final item in xs) { f(item); }',
        'xs.forEach(f);',
      ),
    ]) {
      final r = checkContracts(forwarded, imports: {'worker.dart': src});
      expect(r.issues, isEmpty);
    }
    expect(checkContracts('$forwarded\n$worker').issues, isEmpty);
    final bad = checkContracts(
      forwarded,
      imports: {'worker.dart': brokenWorker},
    );
    final issue = bad.issues.single;
    expect(issue.code, 'call_count_failed');
    expect(issue.counterexample?.inputs, {
      'this': [42],
    });
    expect(issue.counterexample?.callback, 'action');
    expect(issue.counterexample?.actual, 0);
    expect(issue.counterexample?.expected, 1);
  });

  test(
    'normal exits, awaited operations, bool flags and independent checks',
    () {
      expect(checkContracts(save).issues, isEmpty);
      final bad = checkContracts(
        save
            .replaceFirst('await repository.save();', '')
            .replaceFirst(
              'analytics.track();',
              'analytics.track(); analytics.track();',
            ),
      );
      expect(bad.issues.map((i) => i.code), [
        'call_count_failed',
        'call_count_failed',
      ]);
      expect(bad.issues.first.message, contains('=0'));
      expect(bad.issues.last.message, contains('=2'));
      expect(bad.issues.last.counterexample, isNull);
      expect(
        checkContracts(save.replaceFirst('final Repo', 'var Repo')).passed,
        isFalse,
      );
    },
  );

  test('proof conditions constrain loop lengths and early exits', () {
    const sample = '''
/// @requires xs.isNotEmpty && xs.length <= 2
/// @ensures calls(use) >= 1
/// @ensures calls(use) <= 2
void run(List<int> xs, void Function(int) use) {
  for (final x in xs) use(x);
}''';
    expect(checkContracts(sample).issues, isEmpty);
    expect(
      checkContracts(sample.replaceFirst('xs.isNotEmpty', 'xs.isEmpty'))
          .issues
          .single
          .counterexample
          ?.inputs,
      {'xs': <int>[]},
    );
    expect(
      checkContracts(
        sample.replaceFirst('xs.isNotEmpty', 'xs.isEmpty && xs.isNotEmpty'),
      ).issues.first.code,
      'impossible_requires',
    );
    final issue = checkContracts(sample.replaceFirst('<= 2', '<= 3'))
        .issues
        .single;
    expect(issue.counterexample?.relation, '<=');
    expect(issue.counterexample?.inputs['xs'], hasLength(3));
    expect(
      checkContracts(sample.replaceFirst('use(x);', '{ use(x); use(x); }'))
          .passed,
      isFalse,
    );
  });

  test('refuses to infer zero for an escape or unsupported path', () {
    for (final s in [
      'xs.clear();',
      'xs.length = 0;',
      'xs.length++;',
      'xs.removeLast();',
      'final cb = use;',
      'final alias = xs; alias.clear();',
      'use = other;',
      'later(() => use(1));',
      'foo(use);',
      'for (final x in xs) { if (x==1) return; }',
      'for (var i=0;i<xs.length;i++) return;',
      'if (xs.first.isEven) use(2);',
      'late final x=use(4);',
      'xs.map(use);',
      'try { use(3); } finally {}',
      'final keys = [for(final x in xs) if(x>0) use(x)];',
      'for (final use in xs) { print(use); }',
      'throw StateError("bad");',
    ]) {
      final r = checkContracts('''
/// @ensures calls(use) == xs.length
void run(List<int> xs, void Function(int) use) {
  $s
  for (final x in xs) use(x);
}''');
      expect(r.issues.single.code, 'unsupported', reason: s);
      expect(r.issues.single.counterexample, isNull);
    }
  });

  test('rejects unknown, ambiguous, recursive or unbound helper targets', () {
    for (final code in [
      forwarded,
      forwarded.replaceFirst('calls(action)', 'calls(other)'),
      '$forwarded\n$worker\n$worker',
      '$forwarded\n${worker.replaceFirst("f.call(rows.first);", "process(f, rows);")}',
      forwarded.replaceFirst(
        'process(action, copy);',
        'object.process(action, copy);',
      ),
    ]) {
      expect(checkContracts(code).issues.single.code, 'unsupported');
    }
    expect(
      checkContracts(
        forwarded.replaceFirst(
          "import 'worker.dart';",
          "import 'worker.dart' as w;",
        ),
        imports: {'worker.dart': worker},
      ).passed,
      isFalse,
    );
  });
}
