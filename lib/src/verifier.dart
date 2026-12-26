import 'package:smtlib/smtlib.dart';

import 'check.dart';
import 'decisions.dart';
import 'laws.dart';
import 'report.dart';

/// Arithmetic backend for value contracts.
enum PurSolver {
  /// In-process linear integer reasoning without an external executable.
  builtin,

  /// Use an installed Z3 process.
  z3,

  /// Use an installed cvc5 process.
  cvc5,

  /// Look for Z3, then cvc5, then use the built-in checker.
  auto,
}

/// A reusable verifier for the CLI, build tools and Dart scripts.
///
/// Create with [start], await [check] for each source and call [close] in
/// a finally block. The synchronous [checkContracts] API uses only Dart.
final class PurVerifier {
  PurVerifier._(this.solver, this._process);

  /// Selected solver after resolving [PurSolver.auto].
  final PurSolver solver;
  final SmtSolver? _process;
  bool _closed = false;
  bool _active = false;
  int _queries = 0;

  /// Number of external arithmetic queries completed across all files.
  int get queries => _queries;

  /// Opens a solver session. Explicit backends fail if the binary is absent.
  /// Auto skips missing executables only. An error never counts as a proof.
  static Future<PurVerifier> start({
    PurSolver solver = PurSolver.builtin,
    Duration timeout = const Duration(seconds: 5),
    String? executable,
  }) async {
    if (timeout <= Duration.zero) throw ArgumentError.value(timeout, 'timeout');
    if (executable != null &&
        (solver == PurSolver.builtin || solver == PurSolver.auto)) {
      throw ArgumentError(
        'An executable requires an explicit z3 or cvc5 backend.',
      );
    }
    for (final backend in [SmtBackend.z3, SmtBackend.cvc5]) {
      final resolved = PurSolver.values.byName(backend.name);
      if (solver != PurSolver.auto && resolved != solver) continue;
      try {
        return PurVerifier._(
          resolved,
          await SmtSolver.start(
            backend,
            executable: executable,
            timeout: timeout,
          ),
        );
      } on SmtException catch (e) {
        if (solver != PurSolver.auto || !e.missing) rethrow;
      }
    }
    return PurVerifier._(PurSolver.builtin, null);
  }

  /// Checks one file with this session. Throws [SmtException] if an
  /// external solver fails. An unknown decision yields an inconclusive issue.
  /// Pass reachable sources in [imports] as described by [checkContracts].
  /// Enable [modular] to require contract summaries for same-file scalar calls.
  Future<ContractReport> check(
    String source, {
    String path = 'input.dart',
    Map<String, String> imports = const {},
    bool modular = false,
    LawProver? proveLaw,
  }) async {
    if (_closed) throw StateError('Verifier is closed.');
    if (_active) throw StateError('Await the previous check first.');
    final process = _process;
    if (process == null) {
      return checkContracts(
        source,
        path: path,
        imports: imports,
        modular: modular,
        proveLaw: proveLaw,
      );
    }
    _active = true;
    try {
      final input = prepareChecks(source, path, imports, modular, proveLaw);
      for (final verify in input.proofs) {
        final decisions = ExternalDecisions(process);
        await decisions.run(verify);
        _queries += decisions.queries;
      }
      return input.finish();
    } finally {
      _active = false;
    }
  }

  /// Releases the external solver, if one was started.
  Future<void> close() async {
    _closed = true;
    await _process?.close();
  }
}
