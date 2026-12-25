# Proving a caller from a helper's contract

A search uses `-1` for “no match”. A list operation needs a valid index.
The [queue example](../example/checked_calls.dart) checks the boundary
between these two functions.

```dart
/// @ensures permutation(deadlines)
/// @ensures !result || deadlines[0] < now
/// @ensures !result || forall(0, originalIndex(deadlines[0]), (k) => old(deadlines)[k] >= now)
/// @ensures result || forall(0, deadlines.length, (k) => originalIndex(deadlines[k]) == k && deadlines[k] >= now)
bool prioritizeLate(List<int> deadlines, int now) {
  final index = firstLate(deadlines, now);
  if (index == -1) return false;
  promote(deadlines, from: index);
  return true;
}
```

1. Pur verifies the search loop for arbitrary lengths. The result is
   `-1` or an in-range index whose deadline has passed. The prefix before
   a match contains no earlier match.
2. On the `false` exit, the search guarantee covers the whole list.
   On the remaining path, `index != -1` establishes the precondition
   `0 <= from && from < items.length` of `promote`.
3. Pur checks `promote` independently. Its contract preserves all occurrences
   and puts the occurrence from `from` first. Together with the search
   result this establishes the caller's success guarantees.

For `[7, 2, 1, 2]` and `now == 5` the required first occurrence is the
one at index 1. Selecting the smallest deadline or picking the other
`2` violates this contract. The relative order of the remaining entries
is open. The [full drag example](../example/list_state.dart) also specifies
the shifted and untouched ranges.

## Try breaking the chain

Run from the Pur checkout, or copy the example to your own project.

```sh
dart run pur --json example/checked_calls.dart
dart run pur --solver=z3 --json example/checked_calls.dart
```

The first command needs only Dart. The second requires Z3 on the path.
Make one change at a time and restore it between checks.

| Edit | Expected result |
| --- | --- |
| Remove `if (index == -1) return false;` | `requires_failed` at `promote`. A failed search can reach the edit. |
| Remove just `@ensures originalIndex(items[0]) == from` | `unproved_exit` in the caller. A permutation can put any item first. |
| Replace the body of `promote` with `items.removeAt(from);` | `list_permutation` in the helper and `unproved_callee` at the call. |
| Change `xs[i] < cutoff` to `xs[i] <= cutoff` | A deadline equal to the cutoff violates the search guarantee. The caller loses that proof. |

Only completed caller proofs supply `callProofs`. Each entry gives the
qualified caller and callee, one-based `line` and `column`, and counts of
`requires` and `ensures`. The CLI adds the path. A site reached from
multiple paths or a loop is reported once. Read `listProofs` for the
operations and growability requirements inherited from helpers. Look at
`loopProofs` for the actual induction obligations.

## Imported functions

Put the two functions below in the same package and run
`dart run pur --json lib/purchase.dart`. Pur checks `debit` independently,
proves its precondition at the call and uses only its guarantee. Removing
the guard fails at the caller. Replacing the guarantee with
`result >= 0` loses the proof of the exact charge, even with the original
implementation.

```dart
// lib/balance.dart
/// @requires amount >= 0 && amount <= credit
/// @ensures result == credit - amount
int debit(int credit, int amount) => credit - amount;
```

```dart
// lib/purchase.dart
import 'balance.dart' as ledger show debit;

/// @requires credit >= 0 && price >= 0
/// @ensures result == (price > credit ? credit : credit - price)
int purchase(int credit, int price) {
  if (price > credit) return credit;
  return ledger.debit(credit, price);
}
```

Both entry points follow relative and `package:` imports under this package's
`lib/`. The builder tracks the files read for each proof. Use a direct
import at each step. Prefixes, `show` and `hide` work for helpers.
Re-exports, parts, deferred and conditional imports, inherited members and
other packages are outside the resolver. Keep `dart analyze` in CI for type
checking. A `callProofs` entry includes `calleeUri` when it crosses a file
boundary. A failed dependency gives its location in the caller's diagnostic.

For an in-memory check, pass `checkContracts` or `PurVerifier.check` the
entry text, `path: 'package:shop/purchase.dart'` and
`imports: {'package:shop/balance.dart': balanceSource}`. Include every
source on the path, including any concrete implementations. Relative map
keys are relative to the entry file. Imports in each file resolve from
that file. These APIs never fetch missing sources.

## Scalar calls

Loop and list state proofs use verified summaries automatically. An
annotated function forwarding a loop result can use that result directly.
For a chain of same-file integer or Boolean functions, choose `--modular`
to check whether each contract is sufficient for its clients.

```sh
dart run pur --modular --json example/composition.dart
```

For example, weaken the postcondition of `debit` to `result >= 0`. The
body still subtracts the correct amount, so the default scalar check can
derive the exact amount by following that expression. The modular check
of `purchase` fails because the weaker contract also permits other charges.
Strengthen the helper's postcondition to express the relationship the
caller needs. Use the same option in CI. The contract lock tracks the
clauses themselves.

For the Dart APIs pass `modular: true` to `checkContracts` or
`PurVerifier.check`. For build_runner add the option to `build.yaml`.

```yaml
targets:
  $default:
    builders:
      pur:
        options:
          modular: true
```

## How the proof works

A helper is verified with independent symbolic inputs under its own
preconditions. This check is shared within the current file check. An
edited body is checked again on the next run. There is no trusted
declaration-only mode. Recursion, unsupported bodies and inconclusive
solver results cannot justify a caller's assumptions.

For every path reaching a call, Pur evaluates the arguments and proves
the preconditions with the actual bindings. It introduces a fresh result
of the declared type. If the helper can write to a list, Pur also gives
it a fresh output sequence. The caller must succeed for **every** outcome
allowed by the postconditions. A read-only helper retains its inputs.
For a write, state length and frame guarantees explicitly when needed,
with bounds before indexed properties.

Each `old(xs)` refers to its own declaration's entry. After one removal
the next helper sees the shorter input. A proved `permutation(xs)`
transports length and occurrence counts. For each output slot, the
helper's `originalIndex` selects a slot in its own input. Pur follows that
selection through earlier versions for the caller's values, final fields
and original positions. Two consecutive moves can return a card to
its first position even though the second move uses a different source
index. Without a proved permutation the general link across edited
occurrences is unavailable.

## Supported boundary

- Use top-level functions or static methods. Qualify an imported static
  method with its class. Give each helper at least one `@ensures`.
  The source may place a caller before its helper.
- Use synchronous `int`, `bool` or `void` functions with explicit `int`,
  `bool` and `List<T>` arguments. Supply all positional and named arguments.
  A list helper may use one inferred, unbounded element type parameter.
  Keep time, enum, sorting and workflow contracts in their own proof modes.
- Use a call as a statement, a local initializer, the right side of a
  scalar assignment, a return value or an `if` test. Use eager locals
  for intermediate calls. Keep arguments, specifications, arithmetic
  expressions and loop guards free of calls with effects.
- A writer and its caller each need one direct list parameter and a
  [snapshot contract](list_state.md). Do not pass an alias. A loop
  calling a writer must establish its [invariants](invariants.md)
  again after every continuing path.
- Dispatch through an object, callbacks, recursion and asynchronous work
  are outside this mathematical model. Pur checks marked
  declarations. Test the surrounding UI, real list capabilities,
  external inputs and persistence separately. Run `dart analyze` too.
- As with any abstract proof, an unproved goal may indicate a weak
  specification. An abstract state can include an outcome the present
  implementation never produces. Reproduce the behavior before treating
  it as an application bug.

## Checking a workflow across files

Suppose a BLoC accepts an order ID and an account ID, both integers.
An accidental swap still type-checks. Even a repository with passing
local contracts could send the wrong ID. State the required end-to-end
sequence on the handler where the meanings of both IDs are known.

From a checkout of Pur, run the [example](../example/order_flow/lib/order_bloc.dart).

```sh
dart run pur --json example/order_flow/lib/order_bloc.dart
```

1. [OrderBloc](../example/order_flow/lib/order_bloc.dart) declares the
   local call and the operations expected after following it.

   ```dart
   /// @sequence await _submit.run(account, order, emit)
   /// @sequence expanded emit(order)
   /// -> saved = await _api.send(account, order)
   /// -> await _cache.put(account, saved)
   ```

2. [SubmitOrder](../example/order_flow/lib/submit_order.dart) calls
   `pending(id)` and then awaits `_orders.save(owner, id)`. Its ordinary
   `@sequence` checks those two statements. Pur substitutes the caller's
   `emit`, `order` and `account` for `pending`, `id` and `owner`.

3. [OrderRepo](../example/order_flow/lib/order_repo.dart) declares the
   implementation to check. This reference appears only in a comment.

   ```dart
   /// @sequence from CachedOrders in 'data/cached_orders.dart'
   Future<void> save(int owner, int orderId);
   ```

4. [CachedOrders](../example/order_flow/lib/data/cached_orders.dart) implements
   that interface. Pur checks the local sequence against the concrete body,
   including the direct wait for the cache. The contract binds `reply` to
   the local `receipt`. The outer contract calls the same value `saved`.
   Repeated invocations each get a fresh result.

Read `sequenceProofs` in the CLI JSON or the builder's `.pur.json` report.
`steps` contains the checked sequence in the caller's vocabulary. `calls`
gives the source locations and destinations of both links. `via` records
the selected interface method.

**Try breaking it.** In `cached_orders.dart` change `_api.send(user, id)`
to `_api.send(id, user)` in both the code and its comment. Check that file
alone, then rerun the command above. The repository passes. The handler
reports `sequence_mismatch` at step 2. Changing only the body instead yields
`unproved_callee` with the failing file and line. Restore both occurrences.
Use `--check-lock lib` on the full package to detect deleted contracts too.

### What the workflow check covers

- Use straight-line `async` blocks with explicit `Future<T>` return types.
  Give each procedure one local `@sequence` with arguments for every
  statement. Directly await linked calls. A value can cross a link through
  `return await api.read(id)` or an eager final followed by `return reply`.
  Use required positional or named parameters. Pass simple references,
  one field such as `event.id` or a callback's `.call` tear-off.
- A receiver can be a typed parameter or an explicitly typed final field,
  including a primary constructor field. A bound class must directly
  implement or extend the declared owner, with a matching method signature
  and a checked body. The proof assumes runtime dispatch picks that
  implementation. Confirm the registration separately.
- Workflows verify the order, arguments and explicit awaits of the specified
  calls on normal completion. Each unexpanded operation is identified by its
  spelling. Keep data references stable. Use a fresh label for a result
  stored in an eager final local. Pass it as an argument to later calls.
- A wildcard `_` deliberately leaves a value opaque. Nested argument
  expressions, getters, callbacks and external APIs may have effects of
  their own. Pur does not execute them or infer their semantics. Keep tests
  for failures, cancellation, scheduling, persistence and dependency injection.
  Use [failure paths](failures.md) for a terminal try and catch or an
  uncaught error. Branches and loops can use separate local checks.
- Expansion requires at least one checked link. A missing intermediate
  contract can leave an operation as a leaf. Spell out the required
  downstream actions in the outer contract and inspect the links in CI.
