import 'package:pur/pur.dart';
import 'package:test/test.dart';

void main() {
  ContractReport check(String body, [int count = 3]) => checkContracts('''
/// @ensures result.length == $count
List<int> values() $body
''');
  const loop = '''{
    final output = <int>[];
    for (var n = 1; n <= 3; n++) {
      final item = compute(n);
      output.add(item);
    }
    return output;
  }''';

  test('establishes one item per completed iteration', () {
    expect(check(loop).issues, isEmpty);
    expect(check(loop.replaceFirst('n++', '++n')).issues, isEmpty);
    expect(check(loop.replaceFirst('<= 3', '< 4')).issues, isEmpty);
    expect(check(loop.replaceFirst('<= 3', '< 1'), 0).issues, isEmpty);
    final offByOne = check(loop.replaceFirst('<=', '<')).issues.single;
    expect(offByOne.code, 'ensures_failed');
    expect(offByOne.message, contains('found 2'));
  });

  test('plain literals and List.generate have a known cardinality', () {
    expect(check('=> [1,2,3];').issues, isEmpty);
    expect(check('=> List.generate(3, (i) => i);').issues, isEmpty);
    expect(
      check('{return List<int>.generate(3, (i) => i, growable: false);}')
          .issues,
      isEmpty,
    );
    expect(check('=> [1,2];').issues.single.code, 'ensures_failed');
    expect(check('=> [if (ok) 1,2,3];').issues.single.code, 'unsupported');
    expect(check('=> [1, ...data,3];').issues.single.code, 'unsupported');
  });

  for (final (before, after) in [
    ('<int>[]', '<int>[0]'),
    ('final output', 'var output'),
    ('n++', 'n += 2'),
    ('n++', 'n--'),
    ('n <= 3', 'n <= 9223372036854775807'),
    ('n <= 3', 'n <= maximum'),
    ('compute(n)', 'compute(n++)'),
    ('compute(n)', 'compute(++n)'),
    ('compute(n)', 'compute(n = 2)'),
    ('compute(n)', 'compute(() => output.clear())'),
    ('compute(n)', 'output.length'),
    ('output.add(item);', 'output.add(item); output.add(item);'),
    ('output.add(item);', 'if (n != 2) output.add(item);'),
    ('output.add(item);', 'continue;'),
    ('return output;', 'output.removeLast(); return output;'),
    ('return output;', 'return other;'),
  ]) {
    test(
      'cannot justify the length with $after',
      () => expect(
        check(loop.replaceFirst(before, after)).issues.single.code,
        'unsupported',
      ),
    );
  }

  test('does not silently ignore unsupported clauses', () {
    expect(
      checkContracts('''
/// @requires false
/// @ensures result.length == 1
List<int> values() => [1];
''').issues.single.code,
      'unsupported',
    );
  });
}
