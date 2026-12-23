import 'package:pur/pur.dart';
import 'package:test/test.dart';

const within = '''
/// @ensures result == (start <= time && time < end)
bool within(DateTime time, DateTime start, DateTime end) =>
    !time.isBefore(start) && time.isBefore(end);
''';

void main() {
  test('Jiffy comparisons require the library and default precision', () {
    const source = """
import 'package:jiffy/jiffy.dart';
/// @ensures result == (a < time && time < b)
bool inside(Jiffy time, Jiffy a, Jiffy b) => time.isBetween(a,b);
""";
    expect(checkContracts(source).issues, isEmpty);
    final strict = source.replaceFirst('a < time', 'a <= time');
    expect(checkContracts(strict).issues.single.code, 'ensures_failed');
    for (final changed in [
      source.replaceFirst('jiffy/jiffy.dart', 'other/jiffy.dart'),
      source.replaceFirst('a,b)', 'a,b,unit: .day)'),
      source.replaceFirst('a,b)', 'b)'),
      '$source\nclass Jiffy();',
    ]) {
      expect(checkContracts(changed).issues.single.code, 'unsupported');
    }
  });
  test('compares instants on every path including reversed bounds', () {
    for (final body in [
      '!time.isBefore(start) && time.isBefore(end)',
      'time.compareTo(start) >= 0 && end.compareTo(time) > 0',
      '(time.isAfter(start) || time.isAtSameMomentAs(start)) && end.isAfter(time)',
      '!start.isAfter(time) && !time.isAtSameMomentAs(end) && !time.isAfter(end)',
    ]) {
      expect(
        checkContracts('${within.split('=>').first}=> $body;').issues,
        isEmpty,
      );
    }
  });

  test('reports a concrete UTC instant at either incorrect edge', () {
    for (final (source, edge, included) in [
      (
        within.replaceFirst('!time.isBefore(start)', 'time.isAfter(start)'),
        'start',
        false,
      ),
      (
        within.replaceFirst('time.isBefore(end)', '!time.isAfter(end)'),
        'end',
        true,
      ),
    ]) {
      final issue = checkContracts(source).issues.single;
      expect(issue.code, 'ensures_failed');
      final values = {
        for (final match in RegExp(
          r'(\w+)=([^, ]+Z)',
        ).allMatches(issue.message))
          match[1]: DateTime.parse(match[2]!),
      };
      expect(values, hasLength(3));
      expect(values['time'], values[edge]);
      expect(issue.message, contains('result=$included'));
    }
  });

  test('accepts verified predicates, aliases and early returns', () {
    const source =
        '''
$within
/// @requires start < end
/// @ensures result == (from <= time && time < end)
bool slice(DateTime time, DateTime start, DateTime end) {
  final DateTime first = start;
  if (end.isBefore(time)) return false;
  return within(time, first, end);
}
''';
    expect(
      checkContracts(source.replaceFirst('from <=', 'start <=')).issues,
      isEmpty,
    );
    expect(checkContracts(source).issues.single.code, 'unsupported');
  });
  test('the native range applies even to inputs with no explicit bounds', () {
    const code = '''
class Window(final DateTime time, final DateTime until) {
  /// @ensures result == (time < until)
  bool get open => this.time.isBefore(until);
}''';
    expect(checkContracts(code).issues, isEmpty);
  });
  test('a callee precondition rejects reversed time arguments', () {
    final guarded = '/// @requires start < end\n$within';
    final source =
        '''
$guarded
/// @requires start < end
/// @ensures result == (start <= time && time < end)
bool check(DateTime time, DateTime start, DateTime end) => within(time, end, start);
''';
    expect(checkContracts(source).issues.single.code, 'requires_failed');
  });
  for (final expr in [
    'start == time',
    'start.compareTo(time) == 1',
    'start.isAfter(time, unit: .day)',
    'start.isBetween(time, end)',
    'time.isBefore(0)',
    'time.isAfter<DateTime>(start)',
    'time.isBefore(end.toUtc())',
    'start.millisecondsSinceEpoch == 0',
    'time > start',
  ]) {
    test('rejects unsupported comparison $expr', () {
      expect(
        checkContracts('${within.split('=>').first}=> $expr;')
            .issues
            .single
            .code,
        'unsupported',
      );
    });
  }
}
