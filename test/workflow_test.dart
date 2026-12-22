import 'package:code_contracts/code_contracts.dart';
import 'package:test/test.dart';

void main() {
  group('sequence', () {
    ContractReport check(
      String body, [
      String steps = 'await api.save -> emit',
    ]) => checkContracts('''
/// @contract sequence $steps
Future<void> store(bool ok) async { $body }
''');

    test('exact projection across branch joins and early throw', () {
      expect(
        check('''
if (!ok) throw StateError("bad");
if (ok) { await api.save(); } else { final item = await api.save(); }
audit();
emit(Ready());
''').issues,
        isEmpty,
      );
    });

    for (final body in [
      'emit(); await api.save();',
      'if (ok) await api.save(); emit();',
      'await api.save(); if (ok) return; emit();',
      'api.save(); emit();',
      'await api.save(); await api.save(); emit();',
      'await api.save(); emit(); emit();',
      'throw StateError("not implemented");',
      'await other.save(); emit();',
    ]) {
      test('rejects $body', () {
        expect(check(body).issues.single.code, 'sequence_failed');
      });
    }

    for (final body in [
      'while (ok) { await api.save(); } emit();',
      'await api?.save(); emit();',
      'ignore(() async { await api.save(); }); emit();',
      'await Future.wait([api.save()]); emit();',
      'await api.save(); try { emit(); } catch (_) {}',
      'await api.save(); ok ? emit() : log();',
      'await api.save(); late final v = emit();',
    ]) {
      test('rejects unsupported control flow $body', () {
        expect(check(body).issues.single.code, 'unsupported');
      });
    }

    test('tracks return await and rejects invalid syntax', () {
      expect(
        check('return await api.save();', 'await api.save').issues,
        isEmpty,
      );
      expect(check('', 'a ->').issues.single.code, 'invalid_contract');
    });
  });

  group('BLoC registration', () {
    ContractReport check(String body) => checkContracts('''
import 'package:bloc_concurrency/bloc_concurrency.dart';
/// @contract transformer Edit sequential
class Editor extends Bloc<Edit, int> {
  Editor() : super(0) { $body }
}
''');
    const registration = 'on<Edit>(save,transformer:sequential());';
    test('supports classic and primary constructor bodies', () {
      expect(check(registration).issues, isEmpty);
      final r = checkContracts('''
import 'package:bloc_concurrency/bloc_concurrency.dart' as bc;
/// @contract transformer Query restartable
class Search() extends Bloc<Query, int> {
  this : super(0) {
    on<Query>((event,emit) async {},transformer:bc.restartable<Query>());
  }
}
''');
      expect(r.clauses, 1);
      expect(r.issues, isEmpty);
    });
    for (final body in [
      'on<Edit>(save);',
      'on<Edit>(save,transformer:concurrent());',
      'on<Other>(save,transformer:sequential());',
      'on<Edit>(save,transformer:custom.sequential());',
      'if (ready) $registration',
      'void later() { $registration }',
      '$registration $registration',
    ]) {
      test('rejects $body', () => expect(check(body).issues, hasLength(1)));
    }
  });
}
