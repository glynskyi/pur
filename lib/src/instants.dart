part of 'proof.dart';

// DateTime's native range is 100 million days on either side of the epoch.
// The difference between two instants is mathematical, never a Dart int.
final _lastInstant = Integer.number(BigInt.from(8640000000000000000));

final class _Instant(final Integer ticks, final String type) {
  factory input(
    String symbol,
    List<Integer> facts, {
    String type = 'DateTime',
  }) {
    final ticks = Integer.variable(symbol);
    facts.addAll([-_lastInstant - ticks, ticks - _lastInstant]);
    return _Instant(ticks, type);
  }

  String describe(Model model) => DateTime.fromMicrosecondsSinceEpoch(
    ticks.evaluate(model).toInt(),
    isUtc: true,
  ).toIso8601String();
}

// compareTo only specifies the sign. Never treat its result as a duration.
final class _Ordering(final Integer delta);

const _timeMethods = {'isBefore', 'isAfter', 'isAtSameMomentAs', 'compareTo'};

extension on Proof {
  Iterable<_Value> _timeCall(
    MethodInvocation call,
    _Path path,
    Clause? spec,
  ) sync* {
    final offset = spec?.offset ?? call.offset;
    final method = call.methodName.name;
    final args = call.argumentList.arguments;
    if (call.isNullAware ||
        call.isCascaded ||
        call.typeArguments != null ||
        args.length != 1 ||
        args.single is NamedArgument) {
      unsupported(
        offset,
        '$name: use $method with one positional time argument.',
      );
    }
    for (final (p, receiver) in _eval(call.target!, path, spec)) {
      if (receiver is! _Instant || receiver.type != 'DateTime') {
        unsupported(offset, '$name: expected a DateTime receiver.');
      }
      for (final (q, other) in _eval(args.single.argumentExpression, p, spec)) {
        if (other is! _Instant || other.type != receiver.type) {
          unsupported(offset, '$name: compare matching time types.');
        }
        final difference = receiver.ticks - other.ticks;
        switch (method) {
          case 'isBefore':
            yield* _compare(q, difference, '<', offset);
          case 'isAfter':
            yield* _compare(q, difference, '>', offset);
          case 'isAtSameMomentAs':
            yield* _compare(q, difference, '==', offset);
          case 'compareTo':
            yield (q, _Ordering(difference));
          default:
            unsupported(offset, '$name: unknown time comparison.');
        }
      }
    }
  }
}
