import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:pur/pur.dart';
import 'package:pur/translation.dart';
import 'package:test/test.dart';

CollectionEquation lower(
  String declaration, {
  Set<String> pureGetters = const {},
  Set<String> pureCalls = const {},
}) {
  final node =
      parseString(content: declaration).unit.declarations.single
          as FunctionDeclaration;
  return translateCollection(
    node.functionExpression.body,
    pureGetters: pureGetters,
    pureCalls: pureCalls,
  );
}

const range = '''
/// @ensures result == [for (final x in xs) if (0 <= x && x < end) x + 1]
List<int> pages(List<int> xs, int end)''';

void main() {
  test('loop, pipeline and comprehension have the same guarded projection', () {
    const signature = 'List<int> f(List<int> data, int max)';
    final expressions = [
      '=> [for (final x in data) if (x < max) x + 1];',
      '=> data.where((r) => r < max).map((s) => s + 1).toList(growable:false);',
      '''{
        final result = <int>[];
        for (final row in data) {
          if (row < max) result.add(row + 1);
        }
        return result;
      }''',
    ];
    for (final body in expressions) {
      final eq = lower('$signature $body');
      expect(eq.source, 'p0');
      expect(eq.destination, isNull);
      expect(eq.guard, '(element < p1)');
      expect(eq.value, '(element + 1)');
      expect(jsonEncode(eq.toJson()), isNot(contains('row')));
    }
  });

  test('slots distinguish an index, a value, a predicate and a mapper', () {
    const code = '''
List<T> project<T>(List<T> rows, bool Function(int,T) keep, T Function(T) f) =>
    [for(final (item, index) in rows.indexed) if (keep(item, index)) f(index)];
''';
    final eq = lower(code);
    expect(eq.source, 'p0.indexed');
    expect(eq.guard, 'isFn1(index,element)');
    expect(eq.value, 'fn2(element)');
    final swapped = lower(
      code.replaceFirst('keep(item, index)', 'keep(index, item)'),
    );
    expect(swapped.guard, 'isFn1(element,index)');
  });

  test('entry bindings follow property names, including explicit aliases', () {
    const code = '''
Map<V,K> invert<K,V>(Map<K,V> m) =>
  {for(final MapEntry(value: right, key: left) in m.entries) right:left};
''';
    final eq = lower(code);
    expect((eq.key, eq.value), ('value', 'key'));
  });

  test('non-null case and null-aware element mean the same thing', () {
    const signature = 'List<int> compact(List<int?> items)';
    final expression = lower('$signature => [for(final v in items) ?v];');
    final loop = lower('''$signature {
      final out = <int>[];
      for(final v in items) {
        if (v case final n?) out.add(n);
      }
      return out;
    }''');
    expect(loop.toJson(), expression.toJson());
    expect(loop.guard, '(element != nil)');
  });

  test('spread, destination and tuple order are explicit', () {
    final eq = lower('''List<T> join<T>(List<List<T>> input, List<T> buffer) {
      for (final xs in input) buffer.addAll(xs);
      return buffer;
    }''');
    expect((eq.destination, eq.spread), ('p1', true));
    expect(
      lower('List f(List pairs) => [for(final (a,b) in pairs) (b,a)];').value,
      'pair(second,first)',
    );
  });

  test('external calls and reads require explicit purity assumptions', () {
    const code = '''
List<Point> project(List<Sample> samples) =>
  [for(final row in samples) Point(row.at.toDouble(), lo: row.low, hi: row.high)];
''';
    expect(() => lower(code), throwsA(isA<UnsupportedTranslation>()));
    CollectionEquation allowed(String source) => lower(
      source,
      pureGetters: {'at', 'low', 'high'},
      pureCalls: {'Point', '.toDouble'},
    );
    final eq = allowed(code);
    expect(eq.value, contains('get_low(element),get_high(element)'));
    expect(allowed(code.replaceFirst('lo:', 'min:')).value, isNot(eq.value));
    expect(
      () => allowed(code.replaceFirst('row.at', 'row.value')),
      throwsA(isA<UnsupportedTranslation>()),
    );
  });

  test(
    'never drop code, confuse bindings or silently trust unknown effects',
    () {
      for (final body in [
        'async => [for (final x in xs) x];',
        '=> [0, for(final x in xs) x];',
        '=> [for(final x in xs.reversed) x];',
        '=> [for(final xs in xs) xs];',
        '=> [for(final x in xs) unknown];',
        '=> [for(final x in xs) sideEffect(x)];',
        '=> [for(final x in xs) x++];',
        '=> [for(final x in xs) if(x case int y?) y];',
        '=> [for(final x in xs) if(x case final y? when false) y];',
        '=> [for(final x in xs) if(x case final y?) y else y];',
        '=> [for(final x in xs) ...?x];',
        '=> [for(final x in xs) for(final y in xs) y];',
        '=> {for(final x in xs) x};',
        '=> xs.where((x) => check(x)).toList();',
        '=> xs.map((x) => x + 1).where((x) => x > 0).toList();',
        '=> xs.map((x) => x).toList(growable: unknown());',
        '{for(final x in xs){out.add(x);out.add(x);}return out;}',
        '{for(final x in xs)out.add(out);return out;}',
        '{for(final x in xs)out.add(x);return xs;}',
        '{for(final x in out)out.add(x);return out;}',
        '{for(final x in xs){var y=x;out.add(y);}return out;}',
      ]) {
        expect(
          () => lower('List f(List xs, List out) $body'),
          throwsA(isA<UnsupportedTranslation>()),
          reason: body,
        );
      }
    },
  );

  test('eager local expansion has a budget', () {
    final locals = [
      'final b0 = row;',
      for (var i = 1; i < 25; i++) 'final b$i = b${i - 1}+b${i - 1};',
    ];
    expect(
      () => lower('''List f(List xs) {
      final result = [];
      for (final row in xs) {
        ${locals.join('\n')}
        result.add(b24);
      }
      return result;
    }'''),
      throwsA(isA<UnsupportedTranslation>()),
    );
  });

  test('CLI exposes equations separately from contract checking', () async {
    Future<ProcessResult> cli(String name, [List<String> extra = const []]) =>
        Process.run(Platform.resolvedExecutable, [
          'run',
          'pur',
          '--translate=$name',
          'example/collections.dart',
          ...extra,
        ]);
    final ok = await cli('pageNumbers');
    expect(ok.exitCode, 0, reason: '${ok.stderr}');
    expect(
      jsonDecode(ok.stdout as String),
      containsPair('mode', 'translation'),
    );
    expect(ok.stdout, contains('append(out, (1 + element))'));
    expect((await cli('missing')).exitCode, 1);
    expect((await cli('departures')).stderr, contains('[unsupported]'));
    expect((await cli('pageNumbers', ['--write-lock'])).exitCode, 64);
  });

  group('integer list contracts', () {
    test('proves algebraic equivalence for arbitrary bounds and length', () {
      for (final body in [
        '=> [for (final v in xs) if (!(v < 0 || end <= v)) 1 + v];',
        '=> xs.where((row) => row >= 0 && end > row).map((x) => 1+x).toList();',
        '''{
          final out = <int>[];
          for(final v in xs) {
            final keep = end > v && v >= 0;
            if (keep) out.add(v+1);
          }
          return out;
        }''',
      ]) {
        expect(checkContracts('$range $body').issues, isEmpty, reason: body);
      }
    });

    test('a wrong guard gives a concrete failing element and limit', () {
      final issue = checkContracts(
        '$range => [for(final x in xs) if(x>0 && x<end) x+1];',
      ).issues.single;
      expect(issue.code, 'ensures_failed');
      expect(
        issue.message,
        allOf(
          contains('missing item'),
          contains('element=0'),
          contains('end='),
        ),
      );
      expect(issue.line, 1);
    });

    test('an incorrect value on an admitted path has a witness', () {
      final issue = checkContracts(
        '$range => [for(final x in xs) if(x>=0 && x<end) x];',
      ).issues.single;
      expect(issue.code, 'ensures_failed');
      expect(issue.message, allOf(contains('emitted'), contains('element=')));
    });

    test('check overflow even for discarded local initializers', () {
      const body = '''{
        final out = <int>[];
        for(final v in xs) {
          final unused = v+1;
          if(v>=0 && v<end) out.add(v+1);
        }
        return out;
      }''';
      final issue = checkContracts('$range $body').issues.single;
      expect(issue.code, 'possible_overflow');
      expect(issue.message, contains('9223372036854775807'));
    });

    test('a contract uses mathematical integers, code must fit in int64', () {
      const increment = '''
/// @ensures result == [for (final v in xs) v+1]
List<int> f(List<int> xs) => [for (final v in xs) 1+v];
''';
      expect(checkContracts(increment).issues.single.code, 'possible_overflow');
    });

    test('branches, booleans and nonnegative indexed positions', () {
      const code = '''
/// @ensures result == [
///   for (final (i, v) in xs.indexed) enabled ? i+1 : v,
/// ]
List<int> f(List<int> xs, bool enabled) =>
  [for (final (n, v) in xs.indexed) if (!enabled) v else n+1];
''';
      expect(checkContracts(code).issues, isEmpty);
      final issue = checkContracts(code.replaceFirst('else n+1', 'else n'))
          .issues
          .single;
      expect(issue.message, contains('index='));
    });

    test('no skipped values, other sources, wrong sorts or effects', () {
      for (final body in [
        '=> [for(final x in xs) if(x<end && x>=0) true];',
        '=> [for(final x in xs) ...[x]];',
        '=> [for(final x in other) x];',
        '=> [for(final x in xs) pair(x,x)];',
        '=> [for(final x in xs) if(x<end) (x,x)];',
        '=> [for(final x in xs) if(x<end) xs];',
        '=> [for(final x in xs) if(x<end) f(x)];',
      ]) {
        expect(checkContracts('$range $body').passed, isFalse, reason: body);
      }
    });
  });
}
