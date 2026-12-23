import 'package:pur/pur.dart';
import 'package:test/test.dart';

void main() {
  const source = '''
/// @emits Loading -> Loaded
/// @emits catch Loading -> Failed
/// @awaits api.load
Future<void> load(Emitter emit) async {
  emit(const Loading());
  try {
    final value=await api.load();
    emit(Loaded(value));
  } catch (error) {
    log(error);
    emit(Failed(error));
  }
}
''';
  test('distinguishes the failure path from successful completion', () {
    final r = checkContracts(source);
    expect(r.clauses, 3);
    expect(r.issues, isEmpty);
    final wrong = checkContracts(
      source.replaceFirst('Failed(error)', 'Loaded([])'),
    );
    expect(wrong.issues.single.message, contains('(catch)'));
    expect(wrong.issues.single.message, contains('found Loading -> Loaded'));
    expect(
      checkContracts(source.replaceFirst('emit(const Loading());', '')).passed,
      isFalse,
    );
  });
  test('covers early exits and requires each alternative to exist', () {
    const refresh = '''
/// @emits none | Loaded
/// @emits catch none
Future<void> refresh(Emitter emit) async {
  if (stale) return;
  try { emit(Loaded(await read())); } catch (error) { log(error); }
}''';
    expect(checkContracts(refresh).issues, isEmpty);
    expect(
      checkContracts(refresh.replaceFirst('if (stale) return;', '')).passed,
      isFalse,
    );
  });
  test('tracks simple branches and shorthand constructors', () {
    expect(
      checkContracts('''
/// @emits .empty | .ready
void show(Emitter emit) { if (empty) emit(.empty()); else emit(.ready()); }
''').issues,
      isEmpty,
    );
  });
  for (final (before, after) in [
    ('emit(Loaded(value));', 'later(() => emit(Loaded(value)));'),
    ('emit(Loaded(value));', 'emit(Loaded(value)); log();'),
    ('emit(Loaded(value));', 'emit(state);'),
    ('emit(Loaded(value));', 'emit(Loaded(value)); emit(Loaded(value));'),
    ('emit(Failed(error));', 'rethrow;'),
    ('log(error);', 'forward(emit);'),
    ('emit(const Loading());', 'if (ok) emit(const Loading());'),
    ('/// @emits catch Loading -> Failed', ''),
    ('/// @emits Loading -> Loaded', '/// @emits Loading ->'),
  ]) {
    test('rejects mutation $after', () {
      expect(
        checkContracts(source.replaceFirst(before, after)).passed,
        isFalse,
      );
    });
  }
}
