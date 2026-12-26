import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:pur/pur.dart';
import 'package:test/test.dart';

const collect = '''
extension Items<T> on Iterable<T> {
  /// @law result == [for (final x in this) ?convert(x)]
  List<R> defined<R extends Object>(R? Function(T) convert) {
    final out = <R>[];
    for (final item in this) {
      final result = convert(item);
      if (result != null) out.add(result);
    }
    return out;
  }
}''';
const entries = '''
/// @law result == {
/// for (final MapEntry(:key, :value) in rows.entries) key: value}
Map<int,int> forward(Map<int,int> rows) =>
    {for(final MapEntry(:key,:value) in rows.entries) key:value};''';
const sort = '''
/// @law ordered(result, rows, descending: false) &&
/// calls(key) == rows.length
List<int> byKey(List<int> rows, int Function(int) key) => engine(rows,key);''';

AnnotatedNode declaration(String source) =>
    parseString(content: source).unit.declarations.single;

void main() {
  test('native induction uses the original receiver and local bindings', () {
    final report = checkContracts(collect);
    expect(report.issues, isEmpty);
    expect(report.contracts.single, startsWith('Items.defined @law result =='));
    expect(checkContracts(entries).issues, isEmpty);
    expect(
      checkContracts(entries.replaceFirst('key:value', 'value:key'))
          .issues
          .single
          .code,
      'law_unproved',
    );
    expect(
      checkContracts(collect.replaceFirst('?convert(x)', 'convert(x)'))
          .issues
          .single
          .code,
      'law_unproved',
    );
    expect(
      checkContracts(
        collect.replaceFirst('convert(item)', 'convert(item); log(item)'),
      ).issues.single.code,
      'unsupported',
    );
  });
  test('Dartdoc code spans preserve brackets and lock identity', () {
    final markdown = collect
        .replaceFirst('@law result', '@law `result')
        .replaceFirst('convert(x)]', 'convert(x)]`');
    expect(checkContracts(markdown).issues, isEmpty);
    expect(
      checkContracts(markdown).contracts,
      checkContracts(collect).contracts,
    );
    final wrapped = entries
        .replaceFirst('@law result', '@law `result')
        .replaceFirst('key: value}', 'key: value}`');
    expect(checkContracts(wrapped).issues, isEmpty);
    expect(
      checkContracts(wrapped.replaceFirst('key: value}', 'value: key}'))
          .issues
          .single
          .code,
      'law_unproved',
    );
    expect(
      checkContracts(collect.replaceFirst('@law result', '@law `result'))
          .issues
          .single
          .code,
      'invalid_contract',
    );
  });

  test('a different domain, cardinality, alias or callback fails', () {
    const source = '''
/// @law result == [for (final e in a) f(e)]
List<int> project(List<int> a, List<int> b, int Function(int) f, int Function(int) g) =>
  [for(final x in a) f(x)];''';
    expect(checkContracts(source).issues, isEmpty);
    for (final changed in [
      'b) f(x)',
      'a) g(x)',
      'a) if(false) f(x)',
      'a) ...f(x)',
    ]) {
      expect(
        checkContracts(source.replaceFirst('a) f(x)', changed)).passed,
        isFalse,
        reason: changed,
      );
    }
    expect(
      checkContracts(
        '''/// @law result == [for (final x in a) x]
List<int> append(List<int> a,List<int> b){for(final e in a){b.add(e);}return b;}''',
      ).passed,
      isFalse,
    );
  });
  test('closed parameters are read from the annotation', () {
    LawBinding instantiate(String source) => LawBinding.bind(
      declaration(source),
      'ordered(result, rows, descending: direction) && calls(key) == rows.length',
      parameters: {
        'direction': {'true', 'false'},
      },
    );
    final goal = instantiate(sort);
    expect(goal.values, {'direction': 'false'});
    expect(
      instantiate(sort.replaceFirst('false', 'true')).values['direction'],
      'true',
    );
    for (final changed in [
      sort.replaceFirst('false', 'unknown'),
      sort.replaceFirst('false', 'false || true'),
      sort.replaceFirst('calls(key)', 'calls(rows)'),
      sort.replaceFirst('false', 'false /*more*/'),
      sort.replaceFirst('rows.length', 'rows.length || true'),
      sort.replaceFirst('/// @law', '/// @law broken()\n/// @law'),
      sort.replaceFirst('/// @law', '// @law'),
    ]) {
      expect(() => instantiate(changed), throwsFormatException);
    }
    expect(checkContracts(sort).issues.single.code, 'missing_law_model');
    expect(
      checkContracts(
        sort.replaceFirst('false', 'true'),
        proveLaw: (_, _, _) => goal,
      ).issues.single.code,
      'law_unproved',
    );
  });
  test('a binding is tied to the exact declaration and a finite choice', () {
    const pattern =
        'ordered(result, rows, descending: direction) && calls(key) == count';
    LawBinding instantiate(String source) => LawBinding.bind(
      declaration(source),
      pattern,
      parameters: {
        'direction': {'true', 'false'},
        'count': {'0', 'rows.length'},
      },
    );
    final bound = instantiate(sort);
    expect(bound.values['count'], 'rows.length');
    expect(checkContracts(sort, proveLaw: (_, _, _) => bound).passed, isTrue);
    for (final text in [
      sort.replaceFirst('engine(rows,key)', 'engine([],key)'),
      sort.replaceFirst('byKey', 'wrong'),
      sort.replaceFirst('List<int> byKey', '@deprecated\nList<int> byKey'),
    ]) {
      expect(
        checkContracts(text, proveLaw: (_, _, _) => bound).issues.single.code,
        'law_unproved',
      );
    }
    for (final text in [
      sort.replaceFirst('rows.length', 'rows.length + 1'),
      sort.replaceFirst('rows.length', 'rows..length'),
    ]) {
      expect(() => instantiate(text), throwsFormatException);
    }
    const identity = '/// @law result == pair(x, x)\nint f(int x)=>x;';
    LawBinding same(String text) => LawBinding.bind(
      declaration(text),
      'result == pair(a, a)',
      parameters: {
        'a': {'x', 'y'},
      },
    );
    expect(same(identity).values, {'a': 'x'});
    expect(
      () => same(identity.replaceFirst('x, x', 'x, y')),
      throwsFormatException,
    );
  });

  test('an external induction binds every rule to its actual loop', () {
    const code = '''
/// @law finishes(n)
void consume(int n) {
  // @invariant n >= 0
  // @decreases n
  while (n > 0) { n--; }
}''';
    LawBinding bind(String text) {
      final node = declaration(text) as FunctionDeclaration;
      final body = node.functionExpression.body as BlockFunctionBody;
      final loop = body.block.statements.whereType<WhileStatement>().first;
      return LawBinding.bind(
        node,
        'finishes(n)',
        loops: [
          LoopLaw(loop, invariants: ['n >= bound'], decreases: 'n'),
        ],
        parameters: {
          'bound': {'0', '1'},
        },
      );
    }

    final goal = bind(code);
    expect(goal.values['bound'], '0');
    final report = checkContracts(code, proveLaw: (_, _, _) => goal);
    expect(report.passed, isTrue);
    expect(
      report.contracts,
      containsAll([
        'consume loop[1] @invariant n >= 0',
        'consume loop[1] @decreases n',
      ]),
    );
    expect(bind(code.replaceFirst('>= 0', '>= 1')).values['bound'], '1');
    for (final text in [
      code.replaceFirst('// @decreases n', ''),
      code.replaceFirst('invariant n', 'invariant m'),
      code.replaceFirst('while', '// @decreases n\n  while'),
      code.replaceFirst(
        '// @invariant',
        '// @invariant n >= 0\n  // @decreases n\n  while(false) {}\n  // @invariant',
      ),
    ]) {
      expect(() => bind(text), throwsFormatException);
    }
    for (final text in [
      code.replaceFirst('>= 0', '>= 1'),
      code.replaceFirst('decreases n', 'decreases 1'),
      code.replaceFirst('n--;', 'n++;'),
    ]) {
      expect(checkContracts(text, proveLaw: (_, _, _) => goal).passed, isFalse);
    }
    // A provider with only a function theorem cannot erase a loop goal.
    final broken = code.replaceFirst('n--;', 'n++;');
    expect(
      checkContracts(
        broken,
        proveLaw: (_, _, _) =>
            LawBinding.bind(declaration(broken), 'finishes(n)'),
      ).passed,
      isFalse,
    );
  });
  test(
    'custom theorems are scoped to declarations and do not consume @ensures',
    () async {
      const code = '''
class A {
  /// @law stored(value)
  final int value;
  /// @law initializes(value)
  A(this.value);
  /// @law projection(value)
  int get x => value;
}
/// @law constant(4)
const int size = 4;
/// @law identity(x)
/// @ensures result > x
int keep(int x) => x;
''';
      final unit = parseString(content: code).unit;
      final nodes = (unit.declarations.first as ClassDeclaration).body.members;
      final proved = {
        'A.value': LawBinding.bind(nodes[0], 'stored(value)'),
        'A.new': LawBinding.bind(nodes[1], 'initializes(value)'),
        'A.x': LawBinding.bind(nodes[2], 'projection(value)'),
        'size': LawBinding.bind(unit.declarations[1], 'constant(4)'),
        'keep': LawBinding.bind(unit.declarations.last, 'identity(x)'),
      };
      final session = await PurVerifier.start();
      addTearDown(session.close);
      final report = await session.check(
        code,
        proveLaw: (path, name, source) => source == code ? proved[name] : null,
      );
      expect(report.clauses, 6);
      expect(report.issues.single.code, 'ensures_failed');
      expect(report.contracts, contains('A.new @law initializes(value)'));
      expect(
        checkContracts('/// @law wrong()\nint a=0,b=1;').issues.single.code,
        'unattached',
      );
      expect(
        checkContracts('/// @law \nint f()=>42;').issues.single.code,
        'invalid_contract',
      );
    },
  );
  test(
    'CLI checks native laws and refuses to lock an unproved project law',
    () async {
      final dir = Directory.systemTemp.createTempSync('pur_laws_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final script = File('bin/pur.dart').absolute.path;
      final file = File('${dir.path}/example.dart');
      Future<ProcessResult> run(String mode) => Process.run(
        Platform.resolvedExecutable,
        [script, mode, '--json', '--list', 'example.dart'],
        workingDirectory: dir.path,
      );
      file.writeAsStringSync(collect);
      final ok = await run('--write-lock');
      expect(ok.exitCode, 0, reason: '${ok.stdout} ${ok.stderr}');
      final lock = File('${dir.path}/pur.lock').readAsStringSync();
      expect(lock, contains('Items.defined @law'));
      file.writeAsStringSync(sort);
      final no = await run('--write-lock');
      expect(no.exitCode, 1);
      expect(
        (jsonDecode(no.stdout as String) as Map<String, dynamic>)['issues'],
        isNotEmpty,
      );
      expect(File('${dir.path}/pur.lock').readAsStringSync(), lock);
    },
  );
}
