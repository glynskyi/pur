import 'package:code_contracts/code_contracts.dart';
import 'package:test/test.dart';

void main() {
  ContractIssue failure(String source, String code) {
    final issue = checkContracts(source, path: 'sample.dart').issues.single;
    expect(issue.code, code, reason: issue.toString());
    return issue;
  }

  test(
    'relates two inputs, final locals and both paths of an early return',
    () {
      final report = checkContracts('''
/// @contract requires stock >= 0 && count >= 0
/// @contract ensures result >= 0 && result <= stock
/// @contract ensures count > stock || result == stock - count
int reserve(int stock, {required int count}) {
  if (count > stock) return stock;
  final remaining = stock - count;
  return remaining;
}
''');
      expect(report.clauses, 3);
      expect(report.issues, isEmpty);
    },
  );

  test('uses an integer witness for an off-by-one boundary', () {
    final issue = failure('''
/// @contract requires n >= 0
/// @contract ensures result <= 100
int percent(int n) => n > 101 ? 100 : n;
''', 'ensures_failed');
    expect(issue.toString(), contains('sample.dart:2:1'));
    expect(issue.message, contains('n=101, result=101'));
  });

  test('bool flags, unary negation and signed arithmetic', () {
    final r = checkContracts('''
class Policy() {
  /// @contract requires n >= -1_000 && n <= 1_000
  /// @contract ensures result == (blocked ? false : n * 2 > 0)
  bool accept(int n, bool blocked) => !blocked && -n < 0;
}''');
    expect(r.clauses, 2);
    expect(r.issues, isEmpty);
  });

  test('inconsistent requirements cannot imply arbitrary results', () {
    failure('''
/// @contract requires n > 10
/// @contract requires n <= 10
/// @contract ensures false
int f(int n) => n;
''', 'impossible_requires');
  });

  test('detects intermediate overflow even if the final value fits', () {
    final issue = failure('''
/// @contract ensures result == x
int f(int x) => x + 1 - 1;
''', 'possible_overflow');
    expect(issue.message, contains('9223372036854775807'));
    failure('''
/// @contract ensures result >= 0
int f(int x) => x < 0 ? -x : x;
''', 'possible_overflow');
  });

  test('short circuit and unreachable branches do not create overflow', () {
    expect(
      checkContracts('''
/// @contract ensures result
bool f(int n) => n == 9223372036854775807 || n+1 > n;
''').issues,
      isEmpty,
    );
  });

  test('checks enum getter mappings and reports the specific case', () {
    final issue = failure('''
enum Delivery() { slow, rush }
extension Fee on Delivery {
  /// @contract ensures index == 0 || result == 4
  int get fee => switch(this) { .slow => 0, .rush => 5 };
}
''', 'ensures_failed');
    expect(issue.message, contains('Delivery.rush, result=5'));
  });

  test('detects invalid clauses and unsupported syntax', () {
    failure(
      '/// @contract ensures result > 0\ndouble price() => 42;',
      'unsupported',
    );
    for (final (clause, code) in [
      ('requires true', 'invalid_contract'),
      ('ensure x', 'invalid_contract'),
      ('ensures x <=', 'invalid_contract'),
      ('ensures x; void g() {}', 'invalid_contract'),
      ('ensures x', 'unsupported'),
      ('ensures missing > 0', 'unsupported'),
      ('ensures result == x*x', 'unsupported'),
      ('ensures true || typo', 'unsupported'),
    ]) {
      failure('/// @contract $clause\nint f(int x) => x;', code);
    }
    for (final body in [
      '=> x * x;',
      '=> other(x);',
      '{ while(true) {} }',
      '{ x++; return x; }',
    ]) {
      failure('/// @contract ensures true\nint f(int x) $body', 'unsupported');
    }
    failure(
      '/// @contract ensures result\nbool f(int n) { if (n>0) return true; }',
      'missing_return',
    );
  });

  test(
    'ignores string contents but diagnoses orphan directives and syntax',
    () {
      expect(
        checkContracts("const s = '/// @contract ensures false';").clauses,
        0,
      );
      failure('/// @contract ensures false\nclass A {}', 'invalid_contract');
      failure('int f() => 0;\n/// @contract ensures true', 'unattached');
      failure('// @contract ensures false\nint f() => 0;', 'unattached');
      expect(
        checkContracts('/// @contract ensures true\nint f( => 0;')
            .issues
            .first
            .code,
        'syntax',
      );
    },
  );
}
