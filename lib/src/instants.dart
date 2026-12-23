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

/// Two direct filters on the same list are equivalent if and only if
/// they agree on every single element for every pair of endpoints.
extension WindowProof on Proof {
  void checkWindow({
    required Clause clause,
    required String kind,
    required String lower,
    required String upper,
    required Expression actual,
    required String actualKey,
    required Expression expected,
    required String expectedKey,
  }) {
    final facts = <Integer>[];
    final start = _Instant.input(lower, facts, type: kind);
    final end = _Instant.input(upper, facts, type: kind);
    final time = _Instant.input(actualKey.split('.').first, facts, type: kind);
    final bounds = {lower: start, upper: end};
    final entry = _Path(
      {...bounds, actualKey: time},
      facts,
      _context.decisions,
    );
    final mismatches = <(_Path, bool)>[];
    for (final (p, value) in _eval(actual, entry, null)) {
      final kept = _bool(value, actual.offset);
      final input = _Path(
        {...bounds, expectedKey: time},
        p.facts,
        _context.decisions,
      );
      for (final (q, wanted) in _eval(expected, input, clause)) {
        if (kept != _bool(wanted, clause.offset)) mismatches.add((q, kept));
      }
    }
    if (mismatches.isEmpty) return;

    // Prefer a boundary of a nonempty interval over a collapsed pair or
    // arbitrary epoch dates. Each displayed relation is itself satisfiable.
    final ordered = start.ticks - end.ticks + Integer.one;
    for (final key in [lower, upper]) {
      final delta = time.ticks - bounds[key]!.ticks;
      for (final (p, kept) in mismatches) {
        if (_context.decisions.decide([...p.facts, ordered, delta, -delta]) !=
            null) {
          _filterFailure(
            actual,
            kept,
            '$actualKey == $key with $lower < $upper',
          );
        }
      }
    }
    final (witness, kept) = mismatches.first;
    _filterFailure(actual, kept, witness.describe([lower, expectedKey, upper]));
  }

  Never _filterFailure(Expression predicate, bool kept, String witness) {
    throw Problem(
      predicate.offset,
      'ensures_failed',
      '$name: filter ${kept ? "keeps" : "drops"} an item at $witness. '
          'Expected ${kept ? "exclusion" : "inclusion"}.',
    );
  }
}

const _timeMethods = {
  'isBefore',
  'isAfter',
  'isAtSameMomentAs',
  'compareTo',
  'isBetween',
  'isSame',
  'isSameOrBefore',
  'isSameOrAfter',
};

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
        args.length != (method == 'isBetween' ? 2 : 1) ||
        args.any((a) => a is NamedArgument)) {
      unsupported(
        offset,
        '$name: use $method with positional time arguments and default precision.',
      );
    }
    for (final (p, receiver) in _eval(call.target!, path, spec)) {
      if (receiver is! _Instant ||
          !(switch (method) {
            'isBefore' || 'isAfter' => true,
            'isAtSameMomentAs' || 'compareTo' => receiver.type == 'DateTime',
            _ => receiver.type == 'Jiffy',
          })) {
        unsupported(offset, '$name: unexpected receiver for $method.');
      }
      for (final (q, other) in _eval(args.first.argumentExpression, p, spec)) {
        if (other is! _Instant || other.type != receiver.type) {
          unsupported(offset, '$name: compare matching time types.');
        }
        final difference = receiver.ticks - other.ticks;
        switch (method) {
          case 'isBefore':
            yield* _compare(q, difference, '<', offset);
          case 'isAfter':
            yield* _compare(q, difference, '>', offset);
          case 'isAtSameMomentAs' || 'isSame':
            yield* _compare(q, difference, '==', offset);
          case 'isSameOrBefore':
            yield* _compare(q, difference, '<=', offset);
          case 'isSameOrAfter':
            yield* _compare(q, difference, '>=', offset);
          case 'isBetween':
            for (final (r, end) in _eval(
              args.last.argumentExpression,
              q,
              spec,
            )) {
              if (end is! _Instant || end.type != 'Jiffy') {
                unsupported(offset, '$name: expected two Jiffy endpoints.');
              }
              for (final (s, after) in _compare(r, difference, '>', offset)) {
                if (!after) {
                  yield (s, false);
                } else {
                  yield* _compare(s, receiver.ticks - end.ticks, '<', offset);
                }
              }
            }
          case 'compareTo':
            yield (q, _Ordering(difference));
          default:
            unsupported(offset, '$name: unknown time comparison.');
        }
      }
    }
  }
}
