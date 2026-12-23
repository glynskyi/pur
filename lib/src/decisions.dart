import 'dart:convert';

import 'package:smtlib/smtlib.dart';

import 'linear.dart';

typedef Model = Map<String, BigInt>;

/// The arithmetic decision point shared by all proof paths.
abstract interface class Decisions {
  Model? decide(List<Linear> rows);
}

final class BuiltinDecisions implements Decisions {
  const BuiltinDecisions();
  @override
  Model? decide(List<Linear> rows) => solve(rows);
}

final class _Request(final String key, final SmtProblem problem)
    implements Exception;

/// Keep the synchronous API and the external verifier on the very same
/// interpreter. At an unanswered branch, pause and ask the asynchronous
/// backend. Replay only this declaration, consulting previously checked
/// answers keyed by the exact assertions and the original variable labels.
final class ExternalDecisions(final SmtSolver solver) implements Decisions {
  final _answers = <String, SmtResult>{};
  int _visits = 0;
  int get queries => _answers.length;

  Future<void> run(void Function(Decisions) verify) async {
    while (true) {
      try {
        verify(this);
        return;
      } on _Request catch (request) {
        _answers[request.key] = await solver.check(request.problem);
      }
    }
  }

  @override
  Model? decide(List<Linear> rows) {
    // All values are known on a concrete enum/boolean path.
    if (rows.every((r) => r.terms.isEmpty)) {
      return rows.any((r) => r.constant > BigInt.zero) ? null : const {};
    }
    if (++_visits > 50000) {
      throw const Inconclusive('Too many symbolic branches.');
    }
    final zero = SmtInt.value(0);
    final symbols = <String, SmtInt>{};
    SmtInt encode(Linear row) {
      var term = SmtInt.number(row.constant);
      for (final entry in row.terms.entries) {
        final x = symbols.putIfAbsent(
          entry.key,
          () => SmtInt.variable(entry.key),
        );
        term = term + SmtInt.number(entry.value) * x;
      }
      return term;
    }

    final problem = SmtProblem(rows.map((r) => encode(r).le(zero)));
    final key = jsonEncode([problem.variables, problem.declarations]);
    final answer = _answers[key];
    if (answer == null) {
      if (_answers.length >= 256) {
        throw const Inconclusive(
          'Too many solver queries for one declaration.',
        );
      }
      throw _Request(key, problem);
    }
    switch (answer.status) {
      case SmtStatus.unsat:
        return null;
      case SmtStatus.unknown:
        throw Inconclusive('${solver.backend.name} returned unknown.');
      case SmtStatus.sat:
        if (!rows.every((r) => r.evaluate(answer.model) <= BigInt.zero)) {
          throw const Inconclusive('Counterexample failed validation in Dart.');
        }
        return answer.model;
    }
  }
}
