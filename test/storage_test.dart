import 'package:pur/pur.dart';
import 'package:test/test.dart';

ContractReport check(String members, {String clause = 'sameKey(load, save)'}) =>
    checkContracts('''
/// @ensures $clause
class Store(final Cache db, final Cache other) {
  $members
}
''');

void main() {
  const ordinary = '''
    String? load(String id) => db.get(id);
    Future<void> save(String id, String value) => db.put(id, value);
  ''';
  test('matches a final storage field and a shared input', () {
    expect(check(ordinary).issues, isEmpty);
    expect(check(ordinary, clause: 'sameKey(save, load)').issues, isEmpty);
    expect(
      check('''
      final Box box;
      Store(this.box);
      String? get load => box.read('tag');
      void save(String value) => box.write("tag",value);
    ''').issues,
      isEmpty,
    );
  });

  test('resolves constants by value through eager local aliases', () {
    const source = '''
      static const readKey = 'tags';
      static const writeKey = 'tags';
      List<String>? get load => db.getStringList(readKey);
      Future<void> save(List<String> value) async {
        const name = writeKey;
        final alias = name;
        await db.setStringList(alias,value);
      }
    ''';
    expect(check(source).issues, isEmpty);
    final issue = check(
      source.replaceFirst("writeKey = 'tags'", "writeKey = 'tagged'"),
    ).issues.single;
    expect(issue.code, 'key_mismatch');
    expect(issue.message, contains('tagged'));
    expect(issue.message, contains('readKey'));
  });

  const scopes = r'''
    Future<List<String>?> load(Account account) async {
      final key = "items_${account.id}";
      final db = await SharedPreferences.getInstance();
      return db.getStringList(key);
    }
    Future<void> save(Account account, List<Item> rows) async {
      final key = 'items_${account.id}';
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(key, rows.map((r) => r.id).toList());
    }
  ''';
  test('identical local spelling cannot hide a scope change', () {
    expect(check(scopes).issues, isEmpty);
    for (final newKey in [
      r'sale_${account.id}',
      r'items_${account.name}',
      r'items_${account.id}0',
      'items_account.id',
    ]) {
      final wrong = scopes.replaceFirst(r"'items_${account.id}'", "'$newKey'");
      final issue = check(wrong).issues.single;
      expect(issue.code, 'key_mismatch');
      expect(issue.message, contains(newKey));
      expect(issue.line, greaterThan(8));
    }
  });
  test('compares access types and store identities', () {
    for (final change in [
      ordinary.replaceFirst('db.put', 'other.put'),
      ordinary.replaceFirst('db.put', 'db.write'),
      scopes.replaceFirst('setStringList', 'setString'),
      scopes.replaceFirst('save(Account account', 'save(User account'),
    ]) {
      expect(check(change).issues.single.code, 'key_mismatch');
    }
  });
  test(
    'checks names through a joined lock independently from waiting for a write',
    () {
      const code = '''
      static const field = "active";
      Future<String?> get load => lock.synchronized(() async {
        final prefs = await SharedPreferences.getInstance();
        return prefs.containsKey(field) ? prefs.getString(field) : null;
      });
      /// @awaits lock.synchronized -> prefs.setString
      Future<void> save(String id) {
        return lock.synchronized(() async {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(field, id);
        });
      }
    ''';
      expect(check(code).issues, isEmpty);
      final lost = check(code.replaceFirst('await prefs.set', 'prefs.set'));
      expect(lost.issues.single.code, 'awaits_failed');
      final wrong = check(
        code.replaceFirst('setString(field', "setString('inactive'"),
      );
      expect(wrong.issues.single.code, 'key_mismatch');
    },
  );
  test('shadowing a key in a callback or catch cannot match the field', () {
    for (final body in [
      "final key = 'b'; return lock.synchronized(() async => db.getString(key));",
      "try { throw 'b'; } on String catch (key) { return db.getString(key); }",
    ]) {
      expect(
        check('''
        static const key = 'a';
        Future<String?> load() async { $body }
        Future<void> save(String value) => db.setString(key,value);
      ''').issues.single.code,
        'unsupported',
      );
    }
  });

  for (final (before, after) in [
    ('String? load', 'String? missing'),
    ('db.get(id)', 'db.read(id) ?? db.read(id)'),
    ('db.get(id)', 'db?.get(id)'),
    ('db.get(id)', 'db.get(hash(id))'),
    ('db.get(id)', 'db.get(id,id)'),
    ('db.get(id)', 'db.get(key: id)'),
    ('db.get(id)', 'db.get(unknown)'),
    ('db.get(id)', 'db.get<int>(id)'),
    ('db.put(id, value)', 'db.get(id)'),
    ('db.put(id, value)', 'later(() async { await db.put(id, value); })'),
    ('db.put(id, value)', 'db.put(unknown, value)'),
    ('save(String id,', 'save(Cache db, String id,'),
    ('=> db.get(id);', '{ id = "other"; return db.get(id); }'),
    ('=> db.get(id);', '{ var k = id; return db.get(k); }'),
    ('=> db.get(id);', '{ late final k = id; return db.get(k); }'),
    ('=> db.get(id);', '{ final db = getBox(); return db.get(id); }'),
  ]) {
    test(
      'unsupported $after',
      () => expect(
        check(ordinary.replaceFirst(before, after)).issues.single.code,
        'unsupported',
      ),
    );
  }

  for (final clause in [
    'sameKey()',
    'sameKey(load,load)',
    'sameKey(load)',
    'sameKey(load, save, clear)',
    'sameKey(load(),save)',
    'sameKey(load, writer: save)',
    'sameKey<int>(load,save)',
  ]) {
    test(
      'reject $clause',
      () => expect(
        check(ordinary, clause: clause).issues.single.code,
        'invalid_contract',
      ),
    );
  }
}
