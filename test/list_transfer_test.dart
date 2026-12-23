import 'package:pur/pur.dart';
import 'package:test/test.dart';

const models = '''
sealed class Event();
class Processed(final int id) extends Event;
sealed class NewEvent() extends Event;
class Received(final int id) extends NewEvent;
class Item(final int id);

extension Convert on Event {
  Item? item() => switch (this) {
    Received(:final id) => Item(id),
    Processed(:final id) => Item(id),
  };
}
Item? convert(Event e) => switch(e) {
  Received(:final id) => Item(id),
  Processed(:final id) => Item(id),
};
''';

const adapter = '''
extension Items on Iterable<Event> {
  List<Item> select<T extends Event>() => _project<T,Item>(
    make: (row, _) => row.item(),
  );
  List<R> _project<S extends Event,R>({required R? Function(S,int) make}) {
    return whereType<S>().mapNotNull((value) {
      final extra = 1;
      return make(value,extra);
    }).toList();
  }
}''';
const repo = '''
import 'models.dart';
import 'items.dart';
/// @ensures case Received() => Item(id)
List<Item> read(List<Event> events) {
  final incoming = events.select<NewEvent>();
  final rest = events.select<Processed>().take(1);
  final all = [incoming, rest].expand((g) => g).toList();
  return all;
}''';

ContractReport check({
  String source = repo,
  String model = models,
  String helper = adapter,
}) => checkContracts(
  source,
  imports: {'models.dart': model, 'items.dart': helper},
);

void main() {
  test(
    'follows a subfamily through two direct imports and a private helper',
    () {
      expect(check().issues, isEmpty);
      expect(
        check(
          source: repo.replaceFirst(
            '[incoming, rest].expand((g) => g).toList()',
            '[...rest, ...incoming]',
          ),
        ).issues,
        isEmpty,
      );
    },
  );
  test('direct collection maps and local or imported switch mappers', () {
    for (final expression in [
      'events.mapNotNull(convert).toList()',
      'events.map(convert).nonNulls.toList()',
      'events.mapNotNull((e) => convert(e))',
      'events.whereType<Received>().mapNotNull((e) => e.item()).toList()',
      'events.mapNotNull((e) => switch(e) { Received(:final id) => Item(id), _ => null })',
    ]) {
      final body =
          '/// @ensures case Received() => Item(id)\nList<Item> read(List<Event> events) => $expression;';
      expect(
        checkContracts('$models\n$body').issues,
        isEmpty,
        reason: expression,
      );
      expect(check(source: "import 'models.dart';\n$body").issues, isEmpty);
    }
  });
  test('a change only in the imported mapper exposes an item dropped by mapNotNull', () {
    final r = check(
      model: models.replaceFirst('=> Item(id)', '=> enabled ? Item(id) : null'),
    );
    expect(r.issues.single.code, 'mapping_failed');
    expect(r.issues.single.message, contains('Found null'));
    expect(r.issues.single.message, contains('models.dart:'));
    expect(r.issues.single.line, 5);
  });
  for (final (old, change) in [
    ('[incoming, rest]', '[rest]'),
    ('[incoming, rest]', '[incoming, rest, incoming]'),
    ('[incoming, rest]', '[incoming, ...rest]'),
    ('(g) => g', '(g) => []'),
    ('events.select<NewEvent>()', 'events.select<NewEvent>().skip(1)'),
    ('events.select<NewEvent>()', 'other.select<NewEvent>()'),
    ('events.select<NewEvent>()', 'events.select<Processed>()'),
    ('events.select<NewEvent>()', 'events.select<Unknown>()'),
    ('final incoming', 'if (skip) return []; final incoming'),
    ('return all;', 'return [];'),
    ('return all;', 'final removed = all.removeLast(); return all;'),
    ('final rest', 'final copy = incoming; final rest'),
    ('final rest', 'final removed = events.removeLast(); final rest'),
  ]) {
    test('rejects change in returned data $change', () {
      expect(check(source: repo.replaceFirst(old, change)).issues, isNotEmpty);
    });
  }
  for (final (old, change) in [
    ('make(value,extra)', 'make(other,extra)'),
    ('row.item()', 'other.item()'),
    ('_project<T,Item>', '_project<Processed,Item>'),
    ('whereType<S>()', 'whereType<Processed>()'),
    ('whereType<S>()', 'other.whereType<S>()'),
    ('whereType<S>()', 'whereType<S>().skip(1)'),
    (
      'return make(value,extra);',
      'if (ignore) return null; return make(value,extra);',
    ),
  ]) {
    test('rejects changed generic adapter $change', () {
      expect(
        check(helper: adapter.replaceFirst(old, change)).issues,
        isNotEmpty,
      );
    });
  }
  test('checks for a null result before nonNulls removes it', () {
    const body = """import 'models.dart';
/// @ensures case Received() => Item(id)
List<Item> read(List<Event> events) => events.map(convert).nonNulls.toList();
""";
    final result = check(
      source: body,
      model: models.replaceAll('=> Item(id)', '=> null'),
    );
    expect(result.issues.single.message, contains('Found null.'));
    expect(
      check(source: body.replaceFirst('.nonNulls', '.nonNulls.take(1)')).issues,
      isNotEmpty,
    );
  });
  test('rejects a guard that can swallow the selected variant first', () {
    final model = models.replaceFirst(
      'switch (this) {',
      'switch (this) { NewEvent() when hidden => null,',
    );
    expect(
      check(model: model).issues.single.message,
      contains('may intercept Received'),
    );
  });
  test('requires an unambiguous mapper on the actual receiver', () {
    expect(
      check(model: models.replaceFirst('switch (this)', 'switch (other)'))
          .issues,
      isNotEmpty,
    );
    expect(
      check(model: models.replaceFirst('Received(:final id) => Item(id),', ''))
          .issues
          .single
          .code,
      'mapping_failed',
    );
    expect(checkContracts(repo).issues.single.code, 'unsupported');
  });
}
