# pur

Catch a negative invoice, a missing `await` or a changed BLoC transformer before
shipping. Write a rule next to a Dart declaration and check it from the CLI or
`build_runner`. Your app needs no imports, generated Dart files or runtime checks.

The value checker uses symbolic execution to search for an input that breaks a
rule. The workflow checks inspect the structure of your code. Both produce
file and line diagnostics that can fail CI.

The default checker runs entirely in Dart. For calculations such as
`units * unitPrice`, [choose Z3 or cvc5](#products-and-smt-solvers).

## Try a coupon rule

A coupon can bring an invoice down to zero. It should never turn the invoice
into credit. Put this in `lib/billing.dart`, with amounts in cents.

```dart
/// @requires subtotal >= 0 && coupon >= 0
/// @ensures result >= 0 && result <= subtotal
/// @ensures coupon >= subtotal || result == subtotal - coupon
/// @ensures coupon < subtotal || result == 0
int amountDue(int subtotal, int coupon) {
  if (coupon >= subtotal) return 0;
  return subtotal - coupon;
}
```

Use Dart 3.14 or later. In a Flutter app, use `flutter pub add dev:pur`
for installation.

```sh
dart pub add dev:pur
dart run pur --require-contracts lib/billing.dart
```

Try removing the `if`. The next check exits with code 1 and gives you a
reproducible case.

```text
lib/billing.dart:2:1 [ensures_failed] amountDue: result >= 0 && result <= subtotal fails for subtotal=0, coupon=1, result=-1.
```

Restore the guard and the check passes. The last two clauses also catch an
implementation that always returns zero.

**`@requires` describes what must hold on entry.** Pur checks `@ensures` on
every reachable return under those assumptions. It also checks calls between
verified top-level functions in the same file. Validate external inputs and
test other callers separately.

## Choose a contract

Put one directive per documentation line, above any annotations such as
`@override`. Start each line with `/// @` followed by the rule name.

| Risk | Contract | What gets checked |
| --- | --- | --- |
| A debit spends too much | `@requires amount <= credit` | The assumption at each supported call in another verified function |
| Stock goes negative | `@ensures result >= 0` | Every reachable return for allowed inputs |
| Two enum members share a wire code | `@unique` | Distinct integers across the entire enum |
| A higher setting lowers the output | `@increasing` | Strictly increasing integer getter in declaration order |
| A write completes too late | `@sequence await api.save -> await cache.put -> notify` | Order, count and explicit awaits on normal paths |
| A branch drops an await | `@awaits api.save, cache.put` | Every matching direct call site, including cleanup |
| A timeout becomes an empty success | `@on TimeoutException from api.fetch -> return Failure` | Protected await and explicit exits of the typed handler |
| Edits start running concurrently | `@transformer Edit sequential` | One direct `on<Edit>` registration with the named transformer |
| A failed refresh shows stale data | `@emits catch Loading -> Failed` | Named states emitted by the catch path, paired with a normal path rule |

### Value contracts

Start with a small, synchronous business rule. Use explicit `int`, `bool` or same-file enum
types, final locals, `if`, early returns, ternaries, comparisons, boolean
operators, `+`, `-` and multiplication by a constant. Same-file enum getters
also support `index` and simple `switch (this)` expressions. Pur checks all
combinations of enum inputs within its [limits](doc/verification.md).

```dart
/// @requires amount >= 0 && amount <= credit
/// @ensures result == credit - amount
int debit(int credit, {required int amount}) => credit - amount;

/// @requires credit >= 0 && price >= 0
/// @ensures result == (price > credit ? credit : credit - price)
int purchase(int credit, int price) {
  if (price > credit) return credit;
  return debit(credit, amount: price);
}
```

Delete the guard in `purchase` and Pur reports `requires_failed` at the call
to `debit` with `credit=0, price=1`. It checks the helper body using the
caller's path conditions. See [composition.dart](example/composition.dart)
for a second example comparing severity levels by a verified getter.

The checker uses native signed 64-bit integers for Dart operations. It reports
possible intermediate overflow, conflicting preconditions, unsupported
operations and inconclusive checks as failures. Arithmetic in comments uses
mathematical integers. The model does not cover JavaScript number rounding,
floating point, loops, mutable state, recursion or calls across files.

### Products and SMT solvers

When both factors vary, ask a solver to check the price calculation. Pur
treats final `int` and `bool` fields declared in a primary constructor as
inputs to an instance getter.

```dart
class const OrderLine(final int units, final int unitPrice) {
  /// @requires units >= 1 && units <= 100
  /// @requires unitPrice >= 0 && unitPrice <= 5000
  /// @ensures result == units * unitPrice
  /// @ensures result >= 0 && result <= 500000
  int get total => units * unitPrice;
}
```

Save this as `lib/order_line.dart`. Install the
[Z3](https://github.com/Z3Prover/z3/releases) or
[cvc5](https://github.com/cvc5/cvc5/releases) executable on the development
machine or CI runner and put it on PATH. The app ships no solver.

```sh
dart run pur --solver=z3 --require-contracts lib/order_line.dart
```

Try returning `(units + 1) * unitPrice`. Pur reports a concrete order that
would be overcharged. The bounds above are assumptions. Validate them when
creating the order. The getter proof covers only orders within those bounds.

| CLI flag | Solver selection |
| --- | --- |
| `--solver=builtin` | Default. Linear integer arithmetic and finite choices, no external process |
| `--solver=z3` | Require Z3 on PATH |
| `--solver=cvc5` | Require cvc5 on PATH |
| `--solver=auto` | Try Z3, then cvc5, then the built-in checker if both are missing |

Use an explicit backend in CI. `--timeout-ms=5000` sets the default deadline
of five seconds per external query. An unknown answer, timeout or unsupported
operation fails the check. Workflow checks such as `@emits` remain structural.
See [solver setup and failure modes](doc/solvers.md) for builder options and
the asynchronous Dart API.

### Repositories and use cases

```dart
/// @sequence await api.save -> await cache.put -> notify
Future<void> save(String draft, void Function() notify) async {
  final saved = await api.save(draft);
  await cache.put(saved);
  notify();
}
```

Moving the notification above the write, removing `await` or returning early
breaks the sequence. Other calls may occur between the listed steps. The
check follows both branches of an `if` and ignores paths terminated by an
explicit throw. It cannot establish what a callee does with its arguments.

When a step is optional, use `/// @awaits cache.put`. Each named call must
appear at least once and be awaited directly wherever it occurs. Skipping the
write on some paths is allowed. The rule leaves the order open.

### Result or exceptions?

Choose based on what the caller needs to do. A sealed result works well when
a screen needs an exhaustive choice of states. An exception works well when
an outer layer owns recovery. Make the policy for a specific failure explicit
either way.

```dart
/// @on TimeoutException from api.fetch -> return Failure
Future<Result<List<String>>> asResult() async {
  try {
    return Success(await api.fetch());
  } on TimeoutException {
    return Failure('Try again');
  }
}
```

Use `-> throw CatalogUnavailable` to translate or `-> rethrow` to preserve the
exception. The checker also catches `return api.fetch()` in place of
`return await api.fetch()`. A future that fails later could otherwise bypass
the handler. Other exceptions and failures inside a handler may still escape.
See [three implementations](example/errors.dart) and the
[repository guide](doc/repositories.md).

### BLoC

Put `/// @transformer AddItem sequential` on the class. The checker
looks for `on<AddItem>(..., transformer: sequential())` in the constructor.
It understands direct imports of
[bloc_concurrency](https://pub.dev/packages/bloc_concurrency), including
prefixes, and supports `sequential`, `restartable`, `droppable` and `concurrent`.

Each registration has its own event bucket. Two sequential registrations may
overlap. A handler can also start work it never awaits. Use a shared event
type when writes must share a queue, and test the actual scheduling.

Protect a handler's success and recovery paths separately. Here is the
[balance example](example/events.dart).

```dart
/// @awaits read
/// @emits Loading -> Loaded
/// @emits catch Loading -> Failed
Future<void> _refresh(Refresh event, Emitter<Balance> emit) async {
  emit(Loading());
  try {
    final cents = await read();
    emit(Loaded(cents));
  } on Exception catch (error) {
    emit(Failed(error));
  }
}
```

For an early exit with no emission, write `@emits none | Loaded`. Pur checks
the set of explicit emission sequences. Tests still need to cover payloads,
exceptions that escape the handler, cancellation and actual stream events.

## Run in CI

```sh
dart analyze
dart run pur --require-contracts
dart test
```

The CLI defaults to `lib/`. Pass files or directories to change the scope.
`--require-contracts` fails an empty scan. `--json` emits a single report with
`files`, `clauses`, `solver`, `queries`, `passed` and `issues`. Exit status 0 means success, 1 means
a failed check, 64 means invalid options and 66 means an input error.

To catch a deleted or weakened rule even when the code still passes, review
`dart run pur --list`, run `dart run pur --write-lock` and commit `pur.lock`.
Use `dart run pur --check-lock` in CI with the same paths. This also fails an
empty scan. Update the lock locally only when a contract change is intended.
The [example lock](https://github.com/glynskyi/pur/blob/main/pur.lock)
shows the lines a reviewer sees.

If you already use code generation, adding the dev dependency enables the
builder in dependent packages. Run your usual `dart run build_runner build`
or `watch`. The builder checks `lib/` except common generated suffixes and
writes only cache reports. For a quick check of one file, use the CLI.
A filtered build can leave other generators' invalidated outputs missing.
Running `flutter build` by itself does not invoke this checker.

## 18 examples

| Examples | Cases |
| --- | --- |
| [Invoice](example/main.dart) | Coupon redemption |
| [Business rules](example/rules.dart) | Stock reservation, page limits, team access, retry backoff, delivery estimates |
| [Composition](example/composition.dart) | Credit checks across calls, alert severity escalation |
| [SMT solver](example/solver.dart) | Verify a line total and find an overcharged order |
| [Workflows](example/workflows.dart) | Cache update, local deletion, optimistic save |
| [Repository errors](example/errors.dart) | Failure value, domain exception, rethrow |
| [BLoC](example/events.dart) | Ordered cart writes, latest search wins, balance refresh and recovery |

From a checkout run `dart pub get`, `dart run pur --require-contracts example`
and `dart test`. With a solver installed, run `dart run example/solver.dart z3`
or `dart run example/solver.dart cvc5` for the solver example. For Codex, copy the repository's
[optional skill](https://github.com/glynskyi/pur/tree/main/skills/pur)
into `.agents/skills/pur/` in your project.

## Moving from code_contracts

[code_contracts 0.1.0](https://pub.dev/packages/code_contracts/versions/0.1.0)
remains available. To switch, run `dart pub remove code_contracts` and
`dart pub add dev:pur`. Update CI to `dart run pur`, any custom builder key to
`pur` and API imports to `package:pur/pur.dart`. Cache reports now end in
`.pur.json`. Existing `/// @contract requires ...` comments still work.
Shorten them to `/// @requires ...` whenever convenient.

## Scope and inspiration

In [Rattle](https://github.com/anthropics/rattle/blob/main/rattle/docs/GUIDE.md#contracts),
`requires { P }` and `ensures { Q }` sit between a function's signature and
its body. Pur puts those clauses above the signature in Dart comments and
uses Dart expressions such as `result == credit - amount`.
This independent package analyzes a small subset of Dart source. It trusts the
Dart parser, the documented assumptions and its own checker. It provides no
whole-program or machine-code proof. See the [verification model](doc/verification.md)
for limitations, failure modes and the Dart API.
