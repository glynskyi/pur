# From a loop to a regression test

Start with a behavior that a caller relies on. The examples below use invoices
whose due dates are measured in days. An invoice due today has value zero.
See the [complete Dart file](../example/reductions.dart).

## Count overdue invoices

Put this in `lib/invoices.dart` in a Dart package.

```dart
/// @ensures result == days.where((x) => x > 0).length
int countOverdue(List<int> days) {
  var count = 0;
  for (final day in days) {
    if (day > 0) count++;
  }
  return count;
}
```

Run `dart run pur --require-contracts lib/invoices.dart`. Pur compares the
loop with the specified reduction by induction over list prefixes.

1. Both counters start at zero on an empty list.
2. Suppose the first `k` items produced the same counter `a`. The reference
   counts a subset of those items, so `0 <= a && a <= k`.
3. Pick an arbitrary next item. On each feasible branch Pur computes both
   updates from the same `a`. It asks whether either a native arithmetic
   operation can overflow or the updated values can differ.
4. If every such query is unsatisfiable, equality follows for every allowed
   finite list. The bound `a <= k` ensures there is room for the next increment.

No bound on the number of unrolled iterations is needed. The built-in
integer solver, Z3 and cvc5 check the same obligations. All assume a
well-typed program, standard unshadowed collection operations, a stable
list and signed native 64-bit arithmetic. JavaScript precision needs
separate testing.

## Specify the accumulator

| Desired value | Formula after `@ensures result ==` | Assumptions |
| --- | --- | --- |
| Item count | `items.length` | A step adds one |
| Matching count | `items.where((x) => x > 0).length` | A step adds zero or one |
| Total | `items.sum` | Provide enough bounds to exclude overflow |
| Initial credit plus changes | `items.fold(10, (a, x) => a + x)` | A signed literal seed and bounded changes |
| Peak | `items.reduce((a, x) => a >= x ? a : x)` | `@requires items.isNotEmpty` |

A total can overflow at an intermediate step even if the final value fits.
Use assumptions that the caller can establish.

```dart
/// @requires minutes.length <= 31
/// @requires minutes.every((m) => 0 <= m && m <= 1440)
/// @ensures result == minutes.sum
int loggedMinutes(List<int> minutes) =>
    minutes.fold<int>(0, (total, value) => total + value);
```

Here the sum of any prefix of length `k` lies in `[0, 1440 * k]`.
For a general additive fold the corresponding interval is
`[seed + lower * k, seed + upper * k]`. The checker derives it from the
reference update and the declared bounds. A count expressed as a conditional
fold starting at zero can use the same zero-to-`k` invariant as `where`.
Other folds conservatively allow the full native range for the prior value.

Use a synchronous `int` declaration with one `List<int>` and optional scalar
`int` or `bool` inputs. Return a supported reduction directly or initialize
one accumulator, traverse the list in a `for-in` loop and return that
accumulator. The body can branch, bind eager final locals, assign the
accumulator, increment it or use `+=` and `-=`. Keep expressions scalar
and side-effect free. For a nonempty `reduce`, seed from `items.first` and
iterate over `items.skip(1)`. Breaks, extra state, external reads and
mutation of the input are outside this model.

## Count invocations

A list of the right size can conceal a missing callback. The following
contract checks how often a callback runs, even on a singleton.

```dart
extension InvoiceKeys<T> on Iterable<T> {
  /// @ensures calls(selector) == length
  List<int> computeKeys(int Function(T) selector) =>
      [for (final item in this) selector(item)];
}
```

Use `calls(action) == items.length` for a parameter. On a workflow use
`calls(repository.save) == 1` and `calls(analytics.track) <= 1`. Combine with
`@awaits repository.save` for an independent requirement to await the write.
The count concerns direct invocations on normally completing paths. It
does not establish which elements were processed, invocation order, success,
exception behavior, completion of a future or exactly-once delivery to a server.

- Use a function-typed callback parameter, or a method on a parameter or
  final field. A bound can be an input length or a nonnegative literal.
  Pur supports `==`, `!=`, `<=`, `>=`, `<` and `>`.
- Branch on input flags, emptiness and length comparisons. Early returns
  keep the count reached on their own path. Entry conditions can restrict
  the same flags and lengths.
- A direct call adds one. A uniform `for-in` body or list comprehension
  contributes its per-iteration count times the input length. A direct
  `items.forEach(action)` contributes the length. An eager `final` copy
  through `toList()` preserves that length.
- A callback may be passed positionally to one synchronous top-level helper
  with collection and callback arguments. Its body supplies the count.
  Use the same library file or one direct, unprefixed local import under
  `lib/`. For the API, pass that source in `imports` keyed by the import URI.
  The builder reads the helper so editing it invalidates a cached check.
- Assume stable finite inputs, ordinary Dart collection behavior, and
  unambiguous declarations. Calls are identified by their source binding
  and spelling. Exclude hidden aliasing, reentrancy, overrides, and
  interference from other calls or concurrent tasks. Pur rejects unsupported
  transfers, callback escapes and visible length changes in tracked code.

The [KTX experiment](https://github.com/glynskyi/pur/tree/main/tool/ktx#one-contract-two-implementations)
checks the same public sorting method against this rule in two releases.

## Generate a test

In the first example, change `day > 0` to `day >= 0` and run these commands
from the package root. A Flutter project with `flutter_test` can skip
installing `test` and run `flutter test test/pur_regressions` instead.

```sh
dart pub add dev:test
dart run pur --generate-regressions lib/invoices.dart
dart test test/pur_regressions
```

The verification command still exits with status 1. The test should fail
with `Expected: <0>` and `Actual: <1>`. Review the intended rule, fix the
implementation and rerun **the same test**. Commit it alongside the fix.

```dart
expect(subject.countOverdue(<int>[0]), 0);
```

With `--json`, inspect `issues[].counterexample`, `regressions` and
`skippedRegressions`. The optional generator writes only under
`test/pur_regressions/` in the current package. It preserves edited and
previously generated tests, skips linked test directories and never runs
the generated code. The ordinary CLI and builder never generate tests.

Public top-level integer comparisons, supported list reductions and direct
callback counts can supply a replay. Parameters must have concrete values
that can be written as integer, boolean or integer-list literals. Named
collection extensions can be instantiated with `int`. A generated callback
takes zero or one integer, records the call, and returns a supported value
when needed. For count models each concrete collection has at most 128
items. Its contents are arbitrary representatives because only length
matters. Review any external effects before executing the test.

An `unproved_step` diagnostic contains an arbitrary prior state. There may
be no real prefix that reaches it. Pur issues a failing check and withholds
a test. Only a concrete seed or first transition can currently produce a
list witness for induction. A repository that needs mocks, a private
declaration, an unsupported callback signature, a solver timeout or a
possible overflow also needs manual follow-up.
