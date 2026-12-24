# A repository contract starts with the caller

Suppose the catalog request times out. Should the screen show “Try again”,
should an outer retry policy handle the original timeout, or should transport
details stay behind the repository boundary? These decisions lead to different
contracts for the same API call.

| Caller expectation | Handler contract after `@on TimeoutException from api.fetch ->` |
| --- | --- |
| Render the failure as a normal state | `return Failure` |
| Catch a stable domain exception | `throw CatalogUnavailable` |
| Retry using the original timeout and stack | `rethrow` |

[Run all three implementations](../example/errors.dart) with
`dart test test/examples_test.dart` in a checkout.

## Expected failures as data

Use a sealed result when callers need to distinguish actionable outcomes.
For example, “out of stock” and “payment declined” can require different UI.
A switch without a wildcard lets the Dart analyzer flag a missing case when
the hierarchy grows.

```dart
String label(Result<List<String>> result) => switch (result) {
  Success(:final value) => '${value.length} products',
  Failure(:final reason) => reason,
};
```

A `Future<Result<T>>` can also complete with an error. Test the boundary by
having the dependency return `Future.error(TimeoutException('offline'))`.
Assert both the failure variant and the recovery information the UI needs.
A structural check can confirm `return Failure(...)` but cannot tell whether
its message or payload is correct.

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

The same policy works with a named factory. For `return .failure(...)`
spell the directive's action `return .failure`. For a cache update that
only runs on some paths, add `/// @awaits cache.put` when the repository
must wait for each write it starts. If the UI owns recovery, use
`@emits` on the BLoC to review both the loading and recovery states.

Protect the other side of a sealed result too. A switch may cover every
variant and still turn an offline error into an empty list.

```dart
/// @ensures case Success() => Products(value)
/// @ensures case Failure() => RetryView(reason)
CatalogView present(Result<List<String>> result) => switch (result) {
  Success(:final value) => Products(value),
  Failure(:final reason) => RetryView(reason),
};
```

The [complete example](../example/errors.dart) covers both boundaries.
Change the failure arm to `Products([])` and expect `mapping_failed`. If an
empty catalog is a valid business outcome, keep a separate test that
distinguishes a successful empty response from a timeout.

## What completion promises

When the next screen reads local storage, specify the data and the order.
For example, `@sequence saved = await api.save -> await cache.put(saved)`
detects accidentally caching the request. Check the cache implementation
too. A completed wrapper future can hide a storage call that is still in
flight. Test with a delayed fake and assert what the caller can observe
before and after the write completes. For intentional background work,
document how failures are handled and which readers can see stale data.

### A read-after-write test

In the [reading list](../example/cache.dart) the caller needs to open
the article offline immediately after `pin`. Check the same path from
both ends.

1. Attach `@ensures sameKey(saved, replace)` to the repository. Test two
   independent accounts. A constant key shared by both methods can still
   leak state across accounts.
2. Verify `@sequence fresh = await download(id) -> await replace(account, (rows) => rows.contains(fresh)) -> return fresh`.
   Start with no rows, then update an existing row alongside a neighbor.
3. Use `@awaits store.synchronized -> store.put` when the store waits for
   the callback. Block the actual write with a `Completer`. Check that the
   public future stays pending and that a rejected write reaches the caller.
   The test in [examples_test.dart](../test/examples_test.dart) also checks
   that a failed write leaves the next operation usable.
4. Reload from the backend. A memory mirror can update before the platform
   acknowledges a write. A completed `Future<bool>` can also contain `false`.
   Choose a domain failure result or throw an exception according to who
   owns recovery. Awaiting the future alone checks neither decision.

The example serializes writes only. Concurrent read-modify-write cycles
can lose each other's changes. For that requirement use a transaction
covering both the read and the write, or an atomic update in the store.
Test a full snapshot replacement separately from a merge. In particular,
verify the fate of a row omitted from the next successful snapshot.

## When an outer layer owns recovery

```dart
/// @on TimeoutException from api.fetch -> rethrow
Future<List<String>> propagate(void Function() recordTimeout) async {
  try {
    return await api.fetch();
  } on TimeoutException {
    recordTimeout();
    rethrow;
  }
}
```

A cleanup or metrics callback can itself throw. Test that dependency or keep
it out of the recovery path. Prefer `rethrow` when preserving the original
failure matters. If you translate it, preserve enough information for
diagnostics and avoid exposing transport details to callers.

## Review a change

1. Name one failure and decide which layer owns it. Avoid broad catches that
   turn unrelated programming errors into expected states.
2. Check the source of the failure. Inside an async `try`, the difference
   between `return api.fetch()` and `return await api.fetch()` changes which
   handler can observe a future's error.
3. Write the clause and run the checker. In an isolated copy remove `await`
   or make one branch return a success. Confirm the expected diagnostic.
4. Exercise the real method with a failing dependency and an unrelated
   exception. Keep tests for payloads, logging, retries and side effects.

The `@on` clause checks this method's syntax. It does not infer an exception
set for callees, prove non-throwing code or force callers to inspect results.
See [the precise checks](verification.md).
