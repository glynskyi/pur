import 'dart:io';

import 'package:pur/pur.dart';
import 'package:pur/src/imports.dart';
import 'package:test/test.dart';

const _entry = '''
import 'domain/charge.dart' as payments show charge;

/// @requires credit >= 0 && price >= 0
/// @ensures result == (price > credit ? credit : credit - price)
int buy(int credit, int price) {
  if (price > credit) return credit;
  return payments.charge(credit, amount: price);
}
''';

const _charge = '''
import 'package:shop/debit.dart' as math;

/// @requires amount >= 0 && amount <= balance
/// @ensures result == balance - amount
int charge(int balance, {required int amount}) =>
    math.Balance.debit(balance, amount);
''';

const _debit = '''
class Balance {
  /// @requires x >= y && y >= 0
  /// @ensures result == x - y
  static int debit(int x, int y) => x - y;
}
''';

const _imports = {
  'domain/charge.dart': _charge,
  'package:shop/debit.dart': _debit,
};

ContractReport _buy({
  String source = _entry,
  Map<String, String> imports = _imports,
}) => checkContracts(source, path: 'package:shop/app.dart', imports: imports);

void _passes(ContractReport report) {
  expect(report.issues, isEmpty, reason: report.issues.join('\n'));
}

void _fails(ContractReport report, [String? code]) {
  expect(report.passed, isFalse);
  expect(report.callProofs, isEmpty);
  expect(report.sequenceProofs, isEmpty);
  if (code != null) {
    expect(
      report.issues.map((i) => i.code),
      contains(code),
      reason: report.issues.join('\n'),
    );
  }
}

void main() {
  test(
    'prefixed, filtered and package imports preserve independent proofs',
    () {
      final report = _buy();
      _passes(report);
      final call = report.callProofs.single;
      expect(call.calleeUri, 'package:shop/domain/charge.dart');
      expect(call.toJson()['calleeUri'], call.calleeUri);
      expect(call.line, 7);
      expect(call.requires, 1);
      expect(call.ensures, 1);
      _fails(
        _buy(
          source: _entry.replaceFirst('if (price > credit) return credit;', ''),
        ),
        'requires_failed',
      );
      final broken = _buy(
        imports: {
          ..._imports,
          'package:shop/debit.dart': _debit.replaceFirst('=> x - y', '=> x'),
        },
      );
      _fails(broken, 'unproved_callee');
      final issue = broken.issues.single;
      expect(issue.line, 7);
      expect(issue.message, contains('package:shop/domain/charge.dart:6'));
      expect(issue.message, contains('package:shop/debit.dart:'));
      _passes(_buy());
    },
  );

  test('does not trust bodies when a summary is too weak', () {
    _fails(
      _buy(
        imports: {
          ..._imports,
          'domain/charge.dart': _charge.replaceFirst(
            'result == balance - amount',
            'result >= 0',
          ),
        },
      ),
      'unproved_exit',
    );
  });

  test('only visible declarations on the direct import path can be used', () {
    for (final directive in [
      'as payments hide charge',
      'as payments show debit',
      'as other',
      'deferred as payments',
      "if (dart.library.io) 'alt.dart' as payments",
    ]) {
      _fails(
        _buy(source: _entry.replaceFirst('as payments show charge', directive)),
      );
    }
    _fails(_buy(imports: {'other.dart': _charge, 'debit.dart': _debit}));
    _fails(_buy(imports: {..._imports, 'domain/charge.dart': '$_charge @'}));
    _fails(
      _buy(
        source: "import 'other.dart' as payments;\n$_entry",
        imports: {..._imports, 'other.dart': _charge},
      ),
    );
    _fails(
      _buy(
        source: _entry.replaceAll('charge', '_charge'),
        imports: {
          'domain/_charge.dart': _charge.replaceAll('charge', '_charge'),
          'debit.dart': _debit,
        },
      ),
    );
    _fails(
      _buy(
        source: _entry.replaceFirst(
          'return payments.',
          'final payments = credit; return payments.',
        ),
      ),
    );
  });

  test('a callable field or top-level variable shadows an imported helper', () {
    const helper = """
/// @ensures result == x
int identity(int x) => x;
""";
    for (final shadow in [
      'final identity = (int x) => 0;',
      'class Policy { static final identity = (int x) => 0;',
    ]) {
      final member = shadow.startsWith('class');
      final r = checkContracts(
        """
import 'helper.dart';
$shadow
/// @ensures result == x
${member ? 'static ' : ''}int copy(int x) => identity(x);
${member ? '}' : ''}
""",
        imports: {'helper.dart': helper},
      );
      _fails(r);
    }
  });

  test('relative and package aliases cannot hide proof cycles', () {
    const source = """
import 'sub/b.dart';
/// @ensures result == x
int a(int x) => b(x);
""";
    for (final ref in ['../a.dart', 'package:shop/a.dart']) {
      final result = checkContracts(
        source,
        path: 'package:shop/a.dart',
        imports: {
          'sub/b.dart':
              """
import '$ref';
/// @ensures result == y
int b(int y) => a(y);
""",
        },
      );
      _fails(result, 'recursive_call');
    }
  });

  test('a loop and an imported generic writer compose across libraries', () {
    final source = File('example/checked_calls.dart').readAsStringSync();
    final search = source.indexOf('/// @ensures result == -1');
    final move = source.indexOf('/// @requires 0 <= from');
    final start =
        "import 'query.dart';\nimport 'writer.dart' as w;\n"
        "${source.substring(0, search).replaceFirst('promote(', 'w.promote(')}";
    ContractReport check(String writer) => checkContracts(
      start,
      imports: {
        'query.dart': source.substring(search, move),
        'writer.dart': writer,
      },
    );
    final writer = source.substring(move);
    final report = check(writer);
    _passes(report);
    expect(report.callProofs.map((c) => c.calleeUri), [
      'query.dart',
      'writer.dart',
    ]);
    expect(report.listProofs.single.permutation, isTrue);
    _fails(
      check(writer.replaceFirst('items.removeAt(from)', 'items.removeAt(0)')),
      'unproved_callee',
    );
  });

  test(
    'the CLI and builder reader stays under lib and reads each asset once',
    () async {
      final read = <String>[];
      const source =
          """
import 'dart:io';
import 'package:other/wrong.dart';
import '../private.dart';
import 'package:shop/../wrong.dart';
import 'package:shop/domain/charge.dart' as other;
import 'ignored.dart' deferred as delayed;
import 'default.dart' if (dart.library.io) 'io.dart';
$_entry
""";
      final files = await readModelImports(source, 'lib/app.dart', 'shop', (
        path,
      ) async {
        read.add(path);
        return {
          'lib/domain/charge.dart': "import '../app.dart';\n$_charge",
          'lib/debit.dart': _debit,
        }[path];
      });
      expect(read, ['lib/domain/charge.dart', 'lib/debit.dart']);
      _passes(checkContracts(source, imports: files));
    },
  );
}
