import 'dart:io';

import 'package:pur/pur.dart';
import 'package:test/test.dart';

const _field = 'class Entry(final DateTime time, final DateTime other);';
const _body = '''
/// @ensures result == logs.where((e) => from <= e.time && e.time < until)
List<Entry> select(List<Entry> logs, DateTime from, DateTime until) =>
    logs.where((row) => !row.time.isBefore(from) && row.time.isBefore(until)).toList();
''';
const _native = '$_field\n$_body';
const _calendar = '''
import 'package:jiffy/jiffy.dart';
import 'event.dart';
class History(final List<Entry> logs) {
  /// @ensures result == logs.where((e) =>
  ///     lo <= e.time.clock &&
  ///     e.time.clock <= hi)
  List<Entry> get entries {
    final lo = Jiffy.now().subtract(days: 1).startOf(.day);
    final hi = Jiffy.now().subtract(days: 1).endOf(.day);
    return logs.where((row) => row.time.clock.isBetween(lo, hi)).toList(growable:false);
  }
}
extension on DateTime {
  Jiffy get clock => .parseFromMillisecondsSinceEpoch(millisecondsSinceEpoch);
}
''';
const _import = {'event.dart': _field};
const _fixed = '!row.time.clock.isBefore(lo) && !row.time.clock.isAfter(hi)';
const _strict = 'row.time.clock.isBetween(lo, hi)';

void main() {
  test('the spec uses its own row name and comparison order', () {
    for (final spec in [
      'from <= e.time && e.time < until',
      'until > e.time && e.time >= from',
      'e.time < until && e.time >= from',
    ]) {
      final code = _native.replaceFirst(
        'from <= e.time && e.time < until',
        spec,
      );
      expect(checkContracts(code).issues, isEmpty);
    }
    expect(
      checkContracts("import 'event.dart';\n$_body", imports: _import).issues,
      isEmpty,
    );
    expect(checkContracts(_body).issues.single.code, 'unsupported');
  });
  test(
    'plain timestamps, explicit locals and nontrivial equivalent syntax',
    () {
      const source = '''
/// @ensures result == logs.where((x) => a < x && x <= b)
List<DateTime> recent(List<DateTime> logs) {
  final a = DateTime.utc(2020);
  final b = DateTime.now();
  return logs.where((t) {
    return !(a.compareTo(t) >= 0 || t.isAfter(b));
  }).toList();
}''';
      expect(checkContracts(source).issues, isEmpty);
    },
  );
  test('a verified top-level predicate can filter a list', () {
    final body = _native.replaceFirst(
      '!row.time.isBefore(from) && row.time.isBefore(until)',
      'keep(row.time, from, until)',
    );
    const predicate = '''
/// @ensures result == (a <= t && t < b)
bool keep(DateTime t, DateTime a, DateTime b) => !t.isBefore(a) && t.isBefore(b);
''';
    expect(checkContracts('$body\n$predicate').issues, isEmpty);
    expect(
      checkContracts(
        '$body\n${predicate.replaceFirst('!t.isBefore(a)', 't.isAfter(a)')}',
      ).issues,
      hasLength(2),
    );
  });
  test('a field on a conventional class is valid', () {
    final source = _native.replaceFirst(
      _field,
      'class Entry { final DateTime time; Entry(this.time); }',
    );
    expect(checkContracts(source).issues, isEmpty);
  });
  test('returns a precise error at the predicate, not at a copied clause', () {
    final report = checkContracts(_calendar, imports: _import);
    expect(report.clauses, 1);
    expect(
      report.contracts.single,
      contains('lo <= e.time.clock && e.time.clock <= hi'),
    );
    final issue = report.issues.single;
    expect(issue.code, 'ensures_failed');
    expect(
      issue.message,
      contains('drops an item at row.time.clock == lo with lo < hi'),
    );
    expect(issue.line, 10);
    for (final fix in [
      _fixed,
      'row.time.clock.isSameOrAfter(lo) && row.time.clock.isSameOrBefore(hi)',
    ]) {
      expect(
        checkContracts(
          _calendar.replaceFirst(_strict, fix),
          imports: _import,
        ).issues,
        isEmpty,
      );
    }
    expect(
      checkContracts(
        _calendar.replaceFirst('lo <=', 'lo <').replaceFirst('<= hi', '< hi'),
        imports: _import,
      ).issues,
      isEmpty,
    );
  });

  for (final (old, change, reason) in [
    (
      '!row.time.isBefore(from)',
      'row.time.isAfter(from)',
      'drops an item at row.time == from',
    ),
    (
      'row.time.isBefore(until)',
      '!row.time.isAfter(until)',
      'keeps an item at row.time == until',
    ),
    (
      '!row.time.isBefore(from) && row.time.isBefore(until)',
      'row.time.isAtSameMomentAs(from)',
      'Expected',
    ),
    ('row.time.isBefore(until)', 'row.time.isAfter(until)', 'Expected'),
  ]) {
    test('rejects $change', () {
      final issue = checkContracts(_native.replaceFirst(old, change))
          .issues
          .single;
      expect(issue.code, 'ensures_failed');
      expect(issue.message, contains(reason));
    });
  }
  test('does not assume the endpoints are distinct or ordered', () {
    final issue = checkContracts(
      _native.replaceFirst(
        '!row.time.isBefore(from) && row.time.isBefore(until)',
        'from.isAtSameMomentAs(until) || (!row.time.isBefore(from) && row.time.isBefore(until))',
      ),
    ).issues.single;
    expect(issue.message, contains('keeps an item'));
    expect(issue.message, contains('from='));
  });
  test('an endpoint cannot collide with an internal time symbol', () {
    final fail = _native
        .replaceAll('from', 'itemTime')
        .replaceFirst('!row.time.isBefore(itemTime)', 'true');
    expect(checkContracts(fail).issues.single.code, 'ensures_failed');
  });
  for (final (before, after) in [
    ('logs.where((row)', 'old.where((row)'),
    ('row.time.isBefore', 'row.other.isBefore'),
    ('row.time.isBefore', 'row.time.toUtc().isBefore'),
    ('logs.where((row)', 'logs.skip(1).where((row)'),
    (').toList();', ').take(1).toList();'),
    ('e.time < until', 'e.other < until'),
    ('e.time < until', 'e.time < from'),
    ('e.time < until', 'e.time > until'),
    ('e.time < until', 'e.time <= nowhere'),
    ('final DateTime time', 'final int time'),
    ('final DateTime time', 'DateTime time'),
    ('(row) =>', '(row) async =>'),
    ('logs.where((row)', 'logs.where((until)'),
    ('from <= e.time', 'missing <= e.time'),
    ('until) =>', 'until) async =>'),
    ('row.time.isBefore(until)', 'row.time.isBetween(from, until)'),
  ]) {
    test(
      'fails closed on $after',
      () => expect(
        checkContracts(_native.replaceFirst(before, after)).issues,
        isNotEmpty,
      ),
    );
  }
  for (final (before, after) in [
    ('package:jiffy/jiffy.dart', 'other.dart'),
    ('Jiffy get clock', 'Object get clock'),
    ('.parseFromMillisecondsSinceEpoch(millisecondsSinceEpoch)', 'Jiffy.now()'),
    ('lo, hi)', 'lo, hi, unit: .day)'),
    ('final lo', 'var lo'),
    ('final lo', 'if(hidden) return []; final lo'),
    ('final lo', 'logs.clear(); final lo'),
    ('final lo', 'final copy = logs; final lo'),
    ('e.time.clock', 'e.time'),
    ('row.time.clock', 'row.time'),
    ('row.time.clock', 'row.other.clock'),
    ('Jiffy.now().subtract(days: 1).endOf(.day)', 'other()'),
  ]) {
    test('rejects ambiguous time semantics in $after', () {
      expect(
        checkContracts(
          _calendar.replaceAll(before, after),
          imports: _import,
        ).issues.single.code,
        'unsupported',
      );
    });
  }
  for (final backend in [PurSolver.z3, PurSolver.cvc5]) {
    test(
      '$backend proves the repair and locates the same missed edge',
      () async {
        final verifier = await PurVerifier.start(solver: backend);
        addTearDown(verifier.close);
        final issue = (await verifier.check(
          _calendar,
          imports: _import,
        )).issues.single;
        expect(issue.message, contains('== lo with lo < hi'));
        final fixed = await verifier.check(
          _calendar.replaceFirst(_strict, _fixed),
          imports: _import,
        );
        expect(fixed.issues, isEmpty);
        expect(verifier.queries, greaterThan(0));
      },
      skip: Platform.environment['SMTLIB_REQUIRE_SOLVERS'] != '1',
    );
  }
}
