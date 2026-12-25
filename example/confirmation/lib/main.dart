import 'dart:async';

import 'repository.dart';
import 'response.dart';
import 'submit.dart';
import 'workflow.dart';

final class _Transport(final Future<Response> Function() next)
    implements Transport {
  @override
  Future<Response> send(int id) => next();
}

Future<void> main() async {
  const ok = Receipt(true);
  final offline = Exception('offline');
  for (final (label, response, success) in <(String, Response?, bool)>[
    ('confirmed', const Response(null, ok), true),
    ('declined', const Response(null, Receipt(false)), false),
    ('missing data', const Response(null, null), false),
    ('partial data', Response(Exception('denied'), ok), false),
    ('transport error', null, false),
  ]) {
    final pending = Completer<Response>();
    final useCase = Submit(RemoteRepository(_Transport(() => pending.future)));
    final states = <Outcome>[];
    final handler = SaveBloc(useCase).save(42, states.add);
    final result = SaveAsResult(useCase).run(42);
    await Future<void>.delayed(Duration.zero);
    if (states.isNotEmpty) throw StateError('Published before the reply');
    if (response == null) {
      pending.completeError(offline);
    } else {
      pending.complete(response);
    }
    await handler;
    for (final outcome in [states.single, await result]) {
      final matches = switch (outcome) {
        Saved(:final id) => success && id == 42,
        Failed(:final error) =>
          !success &&
              (response == null
                  ? identical(error, offline)
                  : response.error == null || identical(error, response.error)),
      };
      if (!matches) throw StateError('Unexpected $label outcome');
    }
    print('$label -> ${states.single.runtimeType} in both adapters');
  }
}
