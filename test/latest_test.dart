import 'package:pur/pur.dart';
import 'package:test/test.dart';

const _import = "import 'package:bloc_concurrency/bloc_concurrency.dart';";
const _read = 'final value = await api.read(); emit(value);';
const _restart = ', transformer: restartable()';

ContractReport _bloc(
  String registration, {
  String contract = 'latest(Read)',
  String members = '',
  String imports = _import,
}) => checkContracts('''
$imports
/// @ensures $contract
class Cache() extends Bloc<Event, int> {
  this : super(0) { $registration }
  $members
}
''');

ContractReport _inline(
  String body, {
  String policy = '',
  String members = '',
}) => _bloc('on<Read>((e, emit) async { $body }$policy);', members: members);

List<String> _codes(ContractReport report) =>
    report.issues.map((i) => i.code).toList();

void main() {
  test('diagnostics mark post-await emits, including fallback and catch', () {
    final report = _inline('''
      emit(Loading());
      try {
        final rows = await read();
        if (rows.isEmpty) {
          emit(await fallback());
        } else {
          emit(rows);
        }
      } catch (error) {
        emit(Failed(error));
      }
    ''');
    expect(report.clauses, 1);
    expect(_codes(report), List.filled(3, 'stale_emit'));
    expect(report.issues.map((i) => i.line), [8, 10, 13]);
    expect(report.issues.first.message, contains('on<Read>'));
  });

  test('emitter.isDone cannot distinguish two concurrent requests', () {
    const body = 'await read(); if (!emit.isDone) emit(1);';
    expect(_codes(_inline(body)), ['stale_emit']);
    expect(_codes(_inline(body, policy: ', transformer: concurrent()')), [
      'stale_emit',
    ]);
    expect(_inline(body, policy: _restart).issues, isEmpty);
  });

  test('prefixed restartable guards a method with a renamed emitter', () {
    final report = _bloc(
      'on<Read>(_fetch, transformer: bc.restartable<Read>());',
      imports: "import 'package:bloc_concurrency/bloc_concurrency.dart' as bc show restartable;",
      members: 'Future<void> _fetch(Read event, Emitter<int> send) async {send(await read());}',
    );
    expect(report.issues, isEmpty);
  });

  test('each switch arm must replace work cancelled by restartable', () {
    ContractReport check(String guard) => _bloc(
      '''
      on<Read>((event, emit) => switch (event) {
        Open() => _load(event,emit),
        Tick() => _refresh(emit),
      }, transformer: restartable());
    ''',
      members:
          '''
      Future<void> _load(Open event, Emitter<int> emit) async { $_read }
      Future<void> _refresh(Emitter<int> emit) async {
        $guard
        try { $_read } catch (error) { log(error); }
      }
    ''',
    );
    expect(_codes(_inline('', policy: _restart)), ['cancelled_request']);
    expect(check('').issues, isEmpty);
    expect(_codes(check('if (!ready) return;')), ['cancelled_request']);
    expect(_codes(_inline('if (ready) { $_read }', policy: _restart)), [
      'cancelled_request',
    ]);
  });

  test('a returned helper is followed without trusting its name', () {
    final report = _bloc(
      'on<Read>((e, send) => _load(send));',
      members: 'Future<void> _load(Emitter<int> emit) async { $_read }',
    );
    expect(_codes(report), ['stale_emit']);
  });

  test('two independent restartable subscriptions can race', () {
    final report = _bloc('''
      on<Read>((e, emit) async { $_read }$_restart);
      on<Tick>((e, emit) async { $_read }$_restart);
    ''', contract: 'latest(Read, Tick)');
    expect(_codes(report), ['stale_emit', 'stale_emit']);
    expect(report.issues[0].message, contains('Separate'));
  });

  for (final body in [
    'emit(1);',
    'await read();',
    'if (await ready()) emit(1);',
    'final send = emit; await read(); send(1);',
    'await read(); this.emit(1);',
    'return doWork(e,other);',
    'await read(); helper(emit);',
    'read().then((n) => emit(n));',
    'await for (final item in items) { emit(item); }',
    'try { $_read } finally { close(); }',
    'await read(); emit(Data(await next()));',
  ]) {
    test('unsupported handler fails closed: $body', () {
      expect(_codes(_inline(body, policy: _restart)), contains('unsupported'));
    });
  }

  test('the policy must be explicit, known and imported when supplied', () {
    const call = 'on<Read>((e,emit) async { $_read }$_restart);';
    for (final imports in [
      '',
      "import 'package:bloc_concurrency/bloc_concurrency.dart' hide restartable;",
    ]) {
      expect(_codes(_bloc(call, imports: imports)), ['unsupported']);
    }
    for (final policy in [
      'sequential',
      'droppable',
      'other.restartable',
      'custom',
    ]) {
      expect(_codes(_bloc(call.replaceAll('restartable', policy))), [
        'unsupported',
      ]);
    }
    expect(_codes(_bloc('$call $call')), ['transformer_failed']);
    expect(_codes(_bloc(call, contract: 'latest(Other)')), [
      'transformer_failed',
    ]);
  });

  for (final rule in [
    'latest()',
    'latest(Read, Read)',
    'latest(42)',
    'latest(any: Read)',
    'latest<int>(Read)',
    'latest(Read) && true',
    'result',
  ]) {
    test('reject malformed class contract $rule', () {
      expect(_codes(_bloc('', contract: rule)), ['invalid_contract']);
    });
  }
}
