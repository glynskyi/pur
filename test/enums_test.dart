import 'package:pur/pur.dart';
import 'package:test/test.dart';

void main() {
  const priorities = '''
enum Priority() { low, regular, urgent }
extension Rank on Priority {
  /// @unique
  /// @increasing
  int get rank => switch (this) {
    .low => 0,
    .regular => 10,
    .urgent => 20,
  };
}''';
  test('checks uniqueness and monotonicity across all members', () {
    final r = checkContracts(priorities);
    expect(r.issues, isEmpty);
    expect(r.clauses, 2);
    final duplicate = checkContracts(priorities.replaceFirst('20', '10'))
        .issues
        .single;
    expect(duplicate.code, 'duplicate_value');
    expect(duplicate.message, contains('Priority.regular and Priority.urgent'));
    expect(
      checkContracts(priorities.replaceFirst('20', '5')).issues.single.code,
      'not_increasing',
    );
  });
  test('cannot hide collisions with a precondition', () {
    expect(
      checkContracts(
        priorities.replaceFirst('/// @unique', '/// @requires index == 0'),
      ).issues.single.code,
      'invalid_contract',
    );
  });
  test('enumerates pairs with enum results and comparisons', () {
    const source = '''
enum Tier() { basic, plus, pro }
/// @ensures result.index >= a.index && result.index >= b.index
Tier best(Tier a, Tier b) => a.index > b.index ? a : b;
/// @ensures result == (x != .basic)
bool paid(Tier x) => switch (x) { .pro || .plus => true, _ => false };
''';
    expect(checkContracts(source).issues, isEmpty);
    expect(
      checkContracts(source.replaceFirst('> b.index', '< b.index'))
          .issues
          .single
          .message,
      contains('a=Tier.basic, b=Tier.plus'),
    );
  });
  test('rejects ambiguous shorthand and unbounded products', () {
    expect(
      checkContracts('''
enum A() { free }
enum B() { free }
/// @ensures result == .free
A f() => A.free;
''').issues.single.code,
      'unsupported',
    );
    final params = List.generate(11, (i) => 'bool b$i').join(', ');
    expect(
      checkContracts('/// @ensures result\nbool f($params)=>true;')
          .issues
          .single
          .code,
      'inconclusive',
    );
  });
}
