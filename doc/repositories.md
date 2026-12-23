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
