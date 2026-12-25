# What does the caller see when a request fails?

A catalog with zero products and a catalog that failed to load can look
identical. A common cause is a use case that catches an exception and
returns `[]`. Every caller gets a valid list. The error screen and retry
action become unreachable for that failure.

Pur checks one conditional claim at a time. Assume the named operation
throws or completes with an error. Which normal calls are skipped? Does
the original object reach the expected handler?

For a normally completed request with a negative answer or a partial
payload, add a [success condition](success.md) on the same operation.

## Run the example

From a checkout of Pur, run

```sh
dart run pur --json example/catalog/lib/inventory.dart
dart example/catalog/lib/main.dart
```

The [repository](../example/catalog/lib/live_catalog.dart) awaits a
fetch, saves the reply in an eager final and returns it. The
[interface](../example/catalog/lib/catalog.dart) selects the concrete
implementation with `@sequence from`. The [use case](../example/catalog/lib/load_products.dart)
directly awaits the repository. Two [callers](../example/catalog/lib/inventory.dart)
handle an error from the same operation.

```dart
/// @sequence try items = await _load.run(store) -> emit(Ready(items))
/// @sequence expanded items = await _api.fetch(store) -> emit(Ready(items))
/// @on _api.fetch -> emit(Failed(error))
Future<void> refresh(int store, void Function(Inventory) emit) async {
  try {
    final products = await _load.run(store);
    emit(Ready(products));
  } catch (cause) {
    emit(Failed(cause));
  }
}
```

- The local sequence checks the try body against the source, including
  the await, the captured reply and its use.
- The expanded sequence proves which operation supplies the list.
  A helper may use `return await service.read(id)` or
  `reply = await service.read(id) -> return reply`. An intermediate
  fallback, transformation or detached future cannot supply this proof.
- The failure rule selects one awaited leaf. If it fails, the success
  emission is skipped. The catch must pass the caught object into
  `Failed`. The contract symbol `error` identifies the parameter even if
  the code calls it `cause`. Substituting a fresh exception fails.

### Where should an exception become a Result?

Let the layer that owns the recovery decision choose. When a screen needs
to distinguish failure from an empty success, a sealed return type makes
the choice explicit. The other caller does this at a single boundary.

```dart
/// @sequence try items = await _load.run(store) -> return Ready(items)
/// @on _api.fetch -> return Failed(error)
Future<Inventory> run(int store) async {
  try {
    final products = await _load.run(store);
    return Ready(products);
  } catch (cause) {
    return Failed(cause);
  }
}
```

If a higher layer owns retry or cancellation, use `-> rethrow` to
require propagation. Either an absent catch or a direct `rethrow;` alone
preserves the exceptional exit. Pur rejects `throw cause;` as a substitute
for `rethrow;`. For a deliberate translation use `-> throw Offline(error)`.
For a result consumer, check the exhaustive switch separately with
[case rules](verification.md).

The untyped catch in the example can catch programmer errors too. Decide
which failures belong in the application's result type. For a single
typed catch use the existing local form
`@on TimeoutException from api.fetch -> return Failure`. That form checks
typed handler exits. The cross-file rule assumes an arbitrary failure at a
specified call and uses an untyped catch.

## Check the evidence

Read `failureProofs` on the CLI, in the builder report or on a
`ContractReport`. For `InventoryBloc.refresh` look for

| Field | Meaning in this example |
| --- | --- |
| `source`, `sourceUri`, `sourceLine` | `_api.fetch` in `live_catalog.dart` |
| `calls` | The two checked awaits, including dispatch via `Catalog.products` |
| `before` | No earlier operation inside the protected sequence |
| `skipped` | The normal `emit` after the fetch |
| `outcome`, `handlerLine` | `emit(Failed(error))` and the catch location |

Each call has its own route. A completed sibling is absent from that
route. For a write followed by a cache update, a failure of the write
skips the cache update. A failure of the cache update can occur after
the write already completed. Propagation alone does not roll back prior
effects.

**Try a regression.** In `load_products.dart` replace the method and its
local rule with

```dart
/// @sequence try return await _catalog.products(store)
Future<List<int>> run(int store) async {
  try {
    return await _catalog.products(store);
  } catch (_) {
    return [];
  }
}
```

Checking that file alone passes because the local rule covers its try
body. Checking `inventory.dart` now reports `unproved_callee` with a nested
`intercepted_error`. Restore the original and change just the BLoC catch
to `emit(Failed(Exception()))`. This time the caller gets `handler_failed`.

## Scope of the guarantee

- Start with a checked [sequence](composition.md#checking-a-workflow-across-files).
  Use one local rule per procedure. Cover each statement in the straight-line
  body or terminal try. A root may have a simple early type guard such as
  `if (state is! Ready) return;`. The claim applies when the call is reached.
- Name a unique directly awaited operation. A missing, repeated or detached
  source gives `failure_source`. Use one `@on` per operation of interest.
  An unexpanded leaf is an explicit assumption. To detect an empty repository
  method, bind its implementation and name the required transport call.
- Every intervening layer must directly await its child and let the error
  escape. A catch there may contain only `rethrow;`. Branching handlers,
  typed catches, multiple catches and `finally` are outside this model.
- In the root catch, specify every direct action in order. For example,
  `@on api.read -> log(error, stack) -> emit(Failed(error))` checks both
  catch arguments. Use `-> none` only for an empty handler. A log-only
  catch can state its exact logging call. Terminal returns and throws use a
  direct call expression. Use ordinary identifiers and stable field reads.
- The rule describes the suffix after the failure. State the expected
  normal prefix with `@sequence expanded`. An earlier optimistic update
  remains visible. Check `before` and `skipped` before concluding that
  no success was published.
- The proof assumes well-typed Dart, the declared dispatch choices, stable
  references and normal completion of earlier operations and handler actions.
  Arguments marked `_` in a sequence are opaque. Constructor internals,
  callback behavior, transport semantics, actual failure types, cancellation,
  asynchronous scheduling and durability need tests. The sample runtime
  check covers a direct throw and a future completed with an error.
