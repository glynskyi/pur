# Solver setup

The basic checker and `checkContracts` work with Dart alone. Select a local
SMT executable for integer products such as `quantity * price` or for a
linear problem the built-in solver could not decide. The same contract
comments and lock file work across backends.

## Choose a host tool

Install a [Z3 release](https://github.com/Z3Prover/z3/releases) or
[cvc5 release](https://github.com/cvc5/cvc5/releases) for your operating
system and architecture. Put the executable on PATH and check `z3 --version`
or `cvc5 --version` in the same shell you use for Dart. On macOS with
Homebrew you can use `brew install z3`. The solver runs on the developer
machine or CI host. Pur does not download binaries or add native code to
your Flutter application.

```sh
dart run pur --solver=z3 --require-contracts lib/
dart run pur --solver=cvc5 --json --list lib/
```

- With no flag or `--solver=builtin`, the checker uses Dart. A product of
  two variable integers produces an `unsupported` diagnostic.
- `--solver=z3` and `--solver=cvc5` require that executable to start. An
  explicit selection makes the checking environment predictable in CI.
- `--solver=auto` tries Z3, cvc5 and the built-in checker in that order.
  Only an absent executable selects the next option. A broken installation,
  timeout or undecided query always fails the check.
- `--timeout-ms=5000` sets the deadline per external query and during the
  startup handshake. The CLI accepts integers from 1 through 3600000.
  A file or scan can contain multiple queries.

For example, after reviewing the inventory, run
`dart run pur --solver=z3 --write-lock` locally. In CI use
`dart run pur --solver=z3 --check-lock`. Pur records contracts in the lock.
The executable version and concrete counterexamples can vary between machines.

## build_runner

Add the following to the consumer's `build.yaml`, preserving any other
builder configuration.

```yaml
targets:
  $default:
    builders:
      pur:
        options:
          solver: z3
          timeout_ms: 5000
```

Run `dart run build_runner build`. The builder opens an isolated session
per marked input so parallel builds cannot mix solver scopes. Reports stay
in the build cache. CLI flags are separate from builder settings. A fresh CLI
scan is useful after changing an installed solver because build_runner can
reuse cached inputs. Keep the CLI lock check in CI.

## Dart API

```dart
import 'package:pur/pur.dart';

Future<void> main() async {
  final verifier = await PurVerifier.start(
    solver: PurSolver.z3,
    timeout: const Duration(seconds: 5),
  );
  try {
    final report = await verifier.check(
      '/// @ensures result >= 0\nint square(int n) => n * n;',
      path: 'square.dart',
    );
    for (final issue in report.issues) {
      print(issue);
    }
  } finally {
    await verifier.close();
  }
}
```

This square can overflow a native signed integer. Check the domain of `n`
before accepting assumptions about it. See [the order example](../example/solver.dart)
for a bounded product and an intentionally wrong implementation.

Reuse a verifier for multiple source strings, awaiting each call. The API
also accepts an explicit `executable` path with `PurSolver.z3` or
`PurSolver.cvc5`. Catch `SmtException` to report a missing tool, timeout or
protocol error. Dispose of a failed session. A solver's `unknown` reply
produces an `inconclusive` issue in the report.

## What the backend does

Pur parses Dart source locally. All backends share the same symbolic interpreter,
including path conditions, checked calls and arithmetic overflow tests.
When a branch depends on unknown integers, Pur asks whether the constraints
leading to that branch can all hold. The external adapter uses
[smtlib](https://pub.dev/packages/smtlib) and sends quantifier-free integer
formulas over local process pipes. Source files and variable names stay in
Dart. No network service is involved.

- A satisfiable path has an assignment. The client validates that assignment
  with `BigInt` and Pur checks the original integer constraints before using
  the values in a diagnostic.
- An unsatisfiable answer prunes a path. Pur trusts that decision and the
  translation from Dart to arithmetic. It does not check a proof certificate.
- An undecided path, a failed process or a checker limit prevents success.
  Review the failing declaration or simplify the calculation. Avoid editing a
  precondition just to make a diagnostic disappear.

The CLI reuses one solver process. The interpreter replays the current
declaration when a new solver reply arrives, caching exact queries within
that declaration. There is a limit of 256 distinct external queries and
50,000 symbolic decision lookups per declaration, including replay.
`--json` reports the selected `solver` and completed external `queries`.
Zero queries is expected for fully concrete enum and Boolean cases and
for structural checks such as `@awaits` and `@emits`.

Arithmetic in clauses is mathematical. Executable arithmetic must fit
signed 64-bit bounds at every step. The [verification model](verification.md)
lists the supported Dart subset and the remaining assumptions. Selecting
an SMT solver does not enable analysis of arbitrary Dart code, runtime
scheduling, exception payloads or BLoC state contents.
