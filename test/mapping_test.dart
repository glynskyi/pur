import 'package:pur/pur.dart';
import 'package:test/test.dart';

void main() {
  const rule = 'case Paid() => Receipt(id, amount: cents)';
  const arm = 'Paid(:final int id, cents: final int cents)';
  const value = 'Receipt(id, amount: cents)';
  ContractReport check(String cases, {String clause = rule}) =>
      checkContracts('''
/// @ensures $clause
Object? convert(Object event) {
  return switch (event) { $cases, _ => null };
}
''');
  test('matches the selected arm in both body forms', () {
    expect(check('$arm => $value').issues, isEmpty);
    expect(check('$arm => ok ? $value : $value').issues, isEmpty);
    expect(
      checkContracts('''
/// @ensures case Success() => Ready(value)
/// @ensures case Failure() => Retry(cause: error)
State display(Outcome outcome) => switch(outcome) {
  Success(:final value) => Ready(value),
  Failure(:final error) => Retry(cause: error),
};
''').issues,
      isEmpty,
    );
  });
  test('points at a branch that discards an otherwise valid item', () {
    final issue = check('$arm => owner != null ? $value : null').issues.single;
    expect(issue.code, 'mapping_failed');
    expect(issue.message, contains('Found null'));
    expect(issue.line, 3);
  });
  for (final cases in [
    'Paid() => $value',
    'Cancelled() => $value',
    '$arm => Receipt(cents, amount: id)',
    '$arm => Receipt(id, amount: 0)',
    '$arm => Unpaid(id, amount: cents)',
    '$arm => null',
  ]) {
    test(
      'rejects $cases',
      () => expect(check(cases).issues.single.code, 'mapping_failed'),
    );
  }
  for (final cases in [
    '$arm when ok => $value',
    '$arm => $value, $arm => null',
    'Paid(other: final id, :final cents) => $value',
    'Paid(id: 3, :final cents) => $value',
  ]) {
    test(
      'unsupported $cases',
      () => expect(check(cases).issues.single.code, 'unsupported'),
    );
  }
  test(
    'requires a named arm and a direct call, with no trailing statements',
    () {
      for (final clause in [
        'case Paid => $value',
        'case Paid() => null',
        'case Paid() => $value; erase()',
      ]) {
        expect(
          check('$arm => $value', clause: clause).issues.single.code,
          'invalid_contract',
        );
      }
      expect(
        checkContracts('/// @ensures $rule\nint f() => 3;').issues.single.code,
        'unsupported',
      );
    },
  );
  test('dot shorthand factories can carry a failure into a view', () {
    const rule = 'case Paid() => .receipt(id, amount: cents)';
    expect(
      check('$arm => .receipt(id, amount: cents)', clause: rule).issues,
      isEmpty,
    );
    expect(
      check(
        '$arm => .pending(id, amount: cents)',
        clause: rule,
      ).issues.single.code,
      'mapping_failed',
    );
  });
}
