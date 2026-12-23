import 'package:pur/pur.dart';
import 'package:test/test.dart';

void main() {
  const valid = '''
/// @ensures case shipped() => Sent(id, Depot(place), time.raw)
Sent? decode(Payload input) => input.maybeWhen(
  shipped: (x) => Sent(x.id, Depot(x.place), x.time.raw),
  orElse: () => null,
);
''';
  test('matches a named branch and nested fields of the actual payload', () {
    for (final s in [
      valid,
      valid.replaceFirst('maybeWhen', 'when'),
      valid.replaceAll('x.', 'y.').replaceFirst('(x)', '(y)'),
      valid
          .replaceFirst('=> Sent(x.', '{ return Sent(x.')
          .replaceFirst('raw),', 'raw); },'),
    ]) {
      expect(checkContracts(s).issues, isEmpty);
    }
  });
  for (final (before, after) in [
    ('shipped:', 'other:'),
    ('x.id', 'x.place'),
    ('x.id', 'id'),
    ('x.place', 'input.place'),
    ('x.time.raw', 'x.time'),
    ('Sent(x.', 'ok ? null : Sent(x.'),
    ('(x) =>', '(x) async =>'),
    ('(x) =>', '(x, y) =>'),
    ('input.maybeWhen', 'other.maybeWhen'),
    ('input.maybeWhen', 'input?.maybeWhen'),
    ('shipped()', 'orElse()'),
  ]) {
    test('refuses $before replaced by $after', () {
      expect(
        checkContracts(valid.replaceFirst(before, after)).issues,
        isNotEmpty,
      );
    });
  }
}
