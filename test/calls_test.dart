import 'package:pur/pur.dart';
import 'package:test/test.dart';

void main() {
  const debit = '''
/// @requires amount >= 0 && amount <= balance
/// @ensures result == balance - amount
int debit(int balance, {required int amount}) => balance - amount;
''';
  const caller = '''
/// @requires cash >= 0 && cost >= 0
/// @ensures result >= 0 && result <= cash
int buy(int cash, int cost) {
  if (cash < cost) return cash;
  return debit(amount:cost, cash);
}''';
  test('uses caller path facts, including reordered named arguments', () {
    final r = checkContracts(caller + debit);
    expect(r.clauses, 4);
    expect(r.issues, isEmpty);
  });
  test('preconditions are obligations even if caller ignores the answer', () {
    final r = checkContracts(
      debit + caller.replaceFirst('if (cash < cost) return cash;', ''),
    );
    final issue = r.issues.single;
    expect(issue.code, 'requires_failed');
    expect(issue.message, contains('balance=0, amount=1'));
    expect(issue.message, contains('cash=0, cost=1'));
  });
  test(
    'carries branch-specific results across a call with colliding names',
    () {
      const source = '''
/// @ensures result >= 0
int positive(int x) {
  if (x < 0) return 0;
  return x;
}
/// @ensures result == (x > 0 ? x : 0)
int check(int x) => positive(positive(x));
''';
      expect(checkContracts(source).issues, isEmpty);
      expect(
        checkContracts(source.replaceFirst('return x;', 'return 0;'))
            .issues
            .single
            .code,
        'ensures_failed',
      );
    },
  );
  test('rejects recursion, missing contracts, omitted arguments and opaque dispatch', () {
    for (final body in ['f(n)', 'other(n)', 'api.f(n)', 'debit(n)']) {
      final r = checkContracts(
        '$debit\nint other(int n)=> n;\n/// @ensures true\nint f(int n)=> $body;',
      );
      expect(r.issues.single.code, 'unsupported');
    }
  });
  test('checks a binary enum operation against verified priorities', () {
    const source = '''
enum Plan() { basic, plus, enterprise }
extension Plans on Plan {
  /// @unique
  int get rank => index;
  /// @ensures result.rank >= rank && result.rank >= other.rank
  Plan merge(Plan other) => rank > other.rank ? this : other;
}
''';
    expect(checkContracts(source).issues, isEmpty);
    expect(
      checkContracts(source.replaceFirst('rank > other', 'rank < other'))
          .issues
          .single
          .message,
      contains('Plan.plus'),
    );
  });
}
