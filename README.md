# code_contracts

Catch a negative invoice, a missing `await` or a changed BLoC transformer before
shipping. Write a rule next to a Dart declaration and check it from the CLI or
`build_runner`. Your app needs no imports, generated Dart files or runtime checks.

The value checker uses symbolic execution to search for an input that breaks a
rule. The workflow checks inspect the structure of your code. Both produce
file and line diagnostics that can fail CI.

## Try a coupon rule

A coupon can bring an invoice down to zero. It should never turn the invoice
into credit. Put this in `lib/billing.dart`, with amounts in cents.

```dart
/// @contract requires subtotal >= 0 && coupon >= 0
/// @contract ensures result >= 0 && result <= subtotal
/// @contract ensures coupon >= subtotal || result == subtotal - coupon
/// @contract ensures coupon < subtotal || result == 0
int amountDue(int subtotal, int coupon) {
  if (coupon >= subtotal) return 0;
  return subtotal - coupon;
}
```

Use Dart 3.14 or later. In a Flutter app, use `flutter pub add dev:code_contracts`
for installation.

```sh
dart pub add dev:code_contracts
dart run code_contracts --require-contracts lib/billing.dart
```

Try removing the `if`. The next check exits with code 1 and gives you a
reproducible case.

```text
lib/billing.dart:2:1 [ensures_failed] amountDue: result >= 0 && result <= subtotal fails for subtotal=0, coupon=1, result=-1.
```

Restore the guard and the check passes. The last two clauses also catch an
implementation that always returns zero.

**`requires` is an assumption about the caller.** You still need to validate
external inputs. The checker verifies `ensures` for the declared function
under those assumptions. It does not inspect callers.

## Choose a contract

Put one `/// @contract` clause per line above any annotations such as `@override`.

| Risk | Contract | What gets checked |
| --- | --- | --- |
| Stock goes negative | `ensures result >= 0` | Every reachable return for allowed inputs |
| A write completes too late | `sequence await api.save -> await cache.put -> notify` | Order, count and explicit awaits of named direct calls on normal paths |
| A timeout becomes an empty success | `on TimeoutException from api.fetch -> return Failure` | The protected await and explicit exits of the typed handler |
| Edits start running concurrently | `transformer Edit sequential` | One direct `on<Edit>` registration with the named transformer |

### Value contracts

Start with a small, synchronous business rule. Use explicit `int` and `bool`
types, final locals, `if`, early returns, ternaries, comparisons, boolean
operators, `+`, `-` and multiplication by a constant. Same-file enum getters
also support `index` and simple `switch (this)` expressions.

The checker uses native signed 64-bit integers for Dart operations. It reports
possible intermediate overflow, conflicting preconditions, unsupported
operations and inconclusive checks as failures. Arithmetic in comments uses
mathematical integers. The model does not cover JavaScript number rounding,
floating point, loops, mutable state, or other function calls.

### Repositories and use cases

```dart
/// @contract sequence await api.save -> await cache.put -> notify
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

### Result or exceptions?

Choose based on what the caller needs to do. A sealed result works well when
a screen needs an exhaustive choice of states. An exception works well when
an outer layer owns recovery. Make the policy for a specific failure explicit
either way.

```dart
/// @contract on TimeoutException from api.fetch -> return Failure
Future<Result<List<String>>> asResult() async {
  try {
    final products = await api.fetch();
    return Success(products);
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

Put `/// @contract transformer AddItem sequential` on the class. The checker
looks for `on<AddItem>(..., transformer: sequential())` in the constructor.
It understands direct imports of
[bloc_concurrency](https://pub.dev/packages/bloc_concurrency), including
prefixes, and supports `sequential`, `restartable`, `droppable` and `concurrent`.

Each registration has its own event bucket. Two sequential registrations may
overlap. A handler can also start work it never awaits. Use a shared event
type when writes must share a queue, and test the actual scheduling.

## Run in CI

```sh
dart analyze
dart run code_contracts --require-contracts
dart test
```

The CLI defaults to `lib/`. Pass files or directories to change the scope.
`--require-contracts` fails an empty scan. `--json` emits a single report with
`files`, `clauses`, `passed` and `issues`. Exit status 0 means success, 1 means
a failed check, 64 means invalid options and 66 means an input error.

If you already use code generation, adding the dev dependency enables the
builder in dependent packages. Run your usual `dart run build_runner build`
or `watch`. The builder checks `lib/` except common generated suffixes and
writes only cache reports. For a quick check of one file, use the CLI.
A filtered build can leave other generators' invalidated outputs missing.
Running `flutter build` by itself does not invoke this checker.

## 14 examples

| Examples | Cases |
| --- | --- |
| [Invoice](example/main.dart) | Coupon redemption |
| [Business rules](example/rules.dart) | Stock reservation, page limits, team access, retry backoff, delivery estimates |
| [Workflows](example/workflows.dart) | Cache update, local deletion, optimistic save |
| [Repository errors](example/errors.dart) | Failure value, domain exception, rethrow |
| [BLoC](example/events.dart) | Ordered cart writes, latest search wins |

From a checkout run `dart pub get`, `dart run code_contracts --require-contracts example`
and `dart test`. For Codex, copy the repository's
[optional skill](https://github.com/glynskyi/code_contracts/tree/main/skills/code-contracts)
into `.agents/skills/code-contracts/` in your project.

## Scope and inspiration

Inspired by [Rattle's function contracts](https://github.com/anthropics/rattle/blob/main/rattle/docs/GUIDE.md).
This independent package analyzes a small subset of Dart source. It trusts the
Dart parser, the documented assumptions and its own checker. It provides no
whole-program or machine-code proof. See the [verification model](doc/verification.md)
for limitations, failure modes and the Dart API.
