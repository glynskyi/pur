// Run with 'dart run example/solver.dart z3' or substitute cvc5.
import 'package:pur/pur.dart';

/// Business code to check without executing it.
const source = '''
class const OrderLine(final int units, final int unitPrice) {
  /// @requires units >= 1 && units <= 100
  /// @requires unitPrice >= 0 && unitPrice <= 5000
  /// @ensures result == units * unitPrice
  /// @ensures result >= 0 && result <= 500000
  int get total => units * unitPrice;
}
''';

Future<void> main(List<String> args) async {
  final backend = args.isEmpty
      ? PurSolver.z3
      : PurSolver.values.byName(args.single);
  final verifier = await PurVerifier.start(solver: backend);
  try {
    final valid = await verifier.check(source);
    if (!valid.passed) throw StateError(valid.issues.join('\n'));
    print('${valid.clauses} clauses passed with ${verifier.solver.name}.');

    // Accidentally bill one extra unit. Show a concrete failing order.
    final broken = source.replaceFirst('=> units *', '=> (units + 1) *');
    final report = await verifier.check(broken, path: 'order_line.dart');
    if (report.issues.single.code != 'ensures_failed') {
      throw StateError(report.issues.join('\n'));
    }
    print(report.issues.single);
  } finally {
    await verifier.close();
  }
}
