import 'package:pur/pur.dart';
import 'package:test/test.dart';

const tally = '''
/// @ensures result == xs.where((x) => x > 0).length
int countPositive(List<int> xs) {
  var count = 0;
  for (final item in xs) {
    final keep = item >= 1;
    if (keep) count++;
  }
  return count;
}''';

const total = '''
/// @requires xs.length <= 31
/// @requires xs.every((h) => 0 <= h && h <= 24)
/// @ensures result == xs.sum
int hours(List<int> xs) => xs.fold<int>(0, (a, b) => a + b);
''';

const maximum = '''
/// @requires xs.isNotEmpty
/// @ensures result == xs.reduce((old, x) => old >= x ? old : x)
int highest(List<int> xs) {
  var best = xs.first;
  for (final v in xs.skip(1)) {
    if (best < v) best = v;
  }
  return best;
}''';

void main() {
  test('unbounded counts, signed sums, fold and nonempty reduction', () {
    for (final code in [
      tally,
      total,
      maximum,
      total.replaceFirst('0 <= h', '-24 <= h').replaceFirst('a + b', 'b + a'),
      tally.replaceFirst('if (keep) count++;', 'count += keep ? 1 : 0;'),
      tally.replaceFirst(
        'xs.where((x) => x > 0).length',
        'xs.fold(0, (a, x) => x > 0 ? a + 1 : a)',
      ),
      '''
/// @ensures result == xs.length
int size(List<int> xs) {
  int n=0;
  for (final x in xs) ++n;
  return n;
}''',
      '''
/// @ensures result == xs.where((x) => enabled && x < cap).length
int smaller(List<int> xs, int cap, bool enabled) =>
    xs.fold(0, (n,x) => !enabled || cap <= x ? n : 1 + n);
''',
    ]) {
      expect(checkContracts(code).issues, isEmpty, reason: code);
    }
  });

  test('reports real witnesses for seed, count, sum and reduce mutations', () {
    for (final (source, length) in [
      (tally.replaceFirst('count = 0', 'count = 1'), 0),
      (tally.replaceFirst('item >= 1', 'item >= 0'), 1),
      (total.replaceFirst('a + b', 'a - b'), 1),
      (maximum.replaceFirst('best < v', 'best > v'), 2),
    ]) {
      final issue = checkContracts(source).issues.single;
      expect(issue.code, 'ensures_failed', reason: issue.toString());
      final witness = issue.counterexample!;
      expect(witness.inputs['xs'], hasLength(length));
      expect(witness.expected, isNot(witness.actual));
    }
  });

  test('induction hypotheses are not concrete prefixes', () {
    final issue = checkContracts(
      tally.replaceFirst('if (keep)', 'if (keep && count == 0)'),
    ).issues.single;
    expect(issue.code, 'unproved_step');
    expect(issue.counterexample, isNull);
  });

  test('length alone cannot guarantee native safety for arbitrary addends', () {
    final code = total.replaceFirst('/// @requires xs.every', '/// xs.every');
    expect(checkContracts(code).issues.single.code, 'possible_overflow');
    expect(
      checkContracts(total.replaceFirst('31', '9223372036854775807'))
          .issues
          .single
          .code,
      'possible_overflow',
    );
    expect(
      checkContracts(total.replaceFirst('31', '-1')).issues.single.code,
      'impossible_requires',
    );
  });

  test('rejects hidden mutations, aliasing, unsupported domains and seeds', () {
    for (final e in [
      'xs.removeLast();',
      'if (item==0) break;',
      'count=global;',
      'print(count);',
      'other(count);',
      'item++;',
    ]) {
      expect(
        checkContracts(tally.replaceFirst('if (keep)', '$e if (keep)')).passed,
        isFalse,
      );
    }
    for (final code in [
      total.replaceFirst('0 <= h', '1 == 1'),
      total.replaceFirst('h <= 24', 'h < upper'),
      maximum.replaceFirst('skip(1)', 'skip(2)'),
      maximum.replaceFirst('xs.isNotEmpty', 'xs.isEmpty'),
      tally.replaceFirst('return count', 'return count + 1'),
      tally.replaceFirst('in xs', 'in xs.reversed'),
    ]) {
      expect(checkContracts(code).passed, isFalse, reason: code);
    }
  });
}
