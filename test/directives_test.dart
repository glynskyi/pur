import 'package:pur/pur.dart';
import 'package:test/test.dart';

void main() {
  test('shorthand and original syntax give the same inventory', () {
    const source = '''
class Shelf() {
  /// @requires count >= 0
  /// @ensures result >= 0
  int free(int count) => count;
}''';
    final report = checkContracts(source);
    expect(report.passed, isTrue);
    expect(report.contracts, [
      'Shelf.free @requires count >= 0',
      'Shelf.free @ensures result >= 0',
    ]);
    expect(
      checkContracts(source.replaceAll('@', '@contract ')).contracts,
      report.contracts,
    );
  });

  test('ignores other tags and quoted examples but flags singular typos', () {
    expect(
      checkContracts('''/// @deprecated
const text = "/// @ensures false";''').clauses,
      0,
    );
    expect(
      checkContracts('/// @ensure true\nint f()=>1;').issues.single.code,
      'invalid_contract',
    );
    expect(
      checkContracts('/// @ensures result < 0\nint f()=>1;').issues.single.code,
      'ensures_failed',
    );
  });
}
