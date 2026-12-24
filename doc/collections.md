# Can a report lose an item?

Start from two independent facts. A timetable needs one row per departure.
The sum of occupied seats must equal the number of seats booked. A report
with the correct length can still lose every booking for the last departure.

[The examples](../example/collections.dart) use only Dart core libraries.
Run them from a checkout with the following commands.

```sh
dart pub get
dart run pur --require-contracts example/collections.dart
dart test test/examples_test.dart
```

## Choose a check

| Postcondition | What it establishes under the assumptions below |
| --- | --- |
| [Ordered list comprehension](translation.md) | Compare a filter and projection on arbitrary integer items and positions |
| `result.length == 8` | A plain list literal, literal-sized `List.generate` or supported loop produces eight items |
| `result.length == picks.length` | A direct `picks.map(...).toList()` produces one output per input |
| `result[i].slot == i + 1` | At every zero-based output index `i` in a nonempty counted loop, the stored slot is the one-based counter |
| `result.sum(quantity) == picks.sum(units)` | Each input's integer field contributes once to the output |
| `result.sum(channels.amount) == sales.sum(cents)` | Flatten one list field per output and check the nested total through a verified helper |

`i` is local to the index clause. Use `i` or `i + N` on the right, with a
nonnegative decimal literal `N`. The names inside `sum` are field paths.
These expressions live in the comments. They add no methods to `List`.

## How a counted loop works

Use a fresh final empty list, one ascending `for` loop and a direct return
of the list. Initialize the counter with an integer literal, compare it
using `<` or `<=` against a literal limit, and increment it by one with
`++`. Each iteration may declare eager final locals and must add exactly
one item. Pur refuses alternate exits, extra appends, a reference that
could expose the accumulator, and updates to the counter inside the loop.

For totals, state an independent range for the key.

```dart
/// @requires input.every((b) => 1 <= b.slot && b.slot <= 8)
/// @ensures result.length == 8
/// @ensures result[i].slot == i + 1
/// @ensures result.sum(occupied) == input.sum(seats)
List<Departure> departures(List<Booking> input) {
  final output = <Departure>[];
  for (var slot = 1; slot <= 8; slot++) {
    final group = input.where((b) => b.slot == slot);
    output.add(Departure(slot, group.fold<int>(0, (n, b) => n + b.seats)));
  }
  return output;
}
```

Use a single `every` precondition comparing the same key with nonnegative
decimal literals using `<`, `<=`, `>`, `>=` and `&&`. The key can be a final
`int` field or a component of a final `DateTime` field, such as `time.hour`.
Check the precondition at your input boundary. Pur does not verify callers
of list functions. It rejects contradictory key bounds to avoid a rule
that can hold only for empty input.

The filter must compare that key with the loop counter using `==`. A unit
step means two different iterations cannot select the same row. The solver
checks that the key range is feasible, then searches below the first
iteration and above the last. If either search succeeds, the diagnostic
shows an uncovered key. With an upper loop limit and expected length of 7,
the example reports `slot=8`. This reasoning covers arbitrary list lengths
and repeated keys. It does not enumerate every possible input list.

The final step checks the sum expression. For example, `fold<int>` must
start at zero and add the selected field once per row. Replacing it with
`group.length` counts bookings instead of seats. A test with two bookings
of three seats makes the difference visible.

## Other supported transformations

- **One-to-one mapping.** Use `input.map((x) => Row(x.units)).toList()`.
  The output field must be initialized directly with the selected input
  field. Filters and arbitrary conversions require separate checks.
- **Grouping.** The checker recognizes `input.groupBy(...).mapToList((key,
  group) => Row(key, group.sumOf((x) => x.units)))`, optionally preceded
  by `sortedBy`. It accepts `sumBy`, `sumOf` and an additive `fold`. These
  extension names assume the usual grouping and summing semantics. Pur
  has no runtime dependency on an extension library.
- **Grouping a sealed family.** Iterate `Kind.values` or its reverse with
  `map(...).toList()`. Select a group with one exhaustive, unguarded switch
  over the enum. Each arm uses `input.whereType<Variant>()`. Pur compares
  these selections with the direct subclasses declared in the sealed
  library. A duplicated type or a newly added variant without a bucket
  fails the check. For `mapNotNull`, only an empty group may be omitted
  with `group.isEmpty ? null : Row(...)`.
- **Nested totals.** Materialize a filtered group with `toList()`, pass it
  to a helper in the same class or at top level in the same file, and
  put the helper's list directly into the output item. The helper takes
  one positional list and must have its own matching sum contract with
  no preconditions. Both methods must pass. See `hourly` and `byChannel`
  in [collections.dart](../example/collections.dart).

## Check the category as well as the amount

In [the sales example](../example/collections.dart) the same business
decision appears in two places. One method classifies a sale. The other
builds the report. An enum switch can handle every member and still put
the money under the wrong label.

```dart
/// @ensures case Online() => .web
/// @ensures case InStore() => .shop
Channel channelOf(Sale sale) => switch (sale) {
  Online() => Channel.web,
  InStore() => .shop,
};
```

On the grouped method, state which output field identifies the channel.

```dart
/// @ensures result.sum(amount) == sales.sum(cents)
/// @ensures case Online() => Revenue(channel: .web)
/// @ensures case InStore() => Revenue(channel: .shop)
```

Use the sealed family grouping described above. The total rule establishes
that each declared variant contributes once, including repeated sales. Each
case then relates one of those variants to one label. Pur checks both the
`whereType` selection and the actual constructor argument for the final
enum field. The latter must be the current iteration variable. A fixed
label or a computed conversion fails the check.

The output pattern names one field, regardless of the constructor's
parameter order. Use either `.web` or `Channel.web`. Only named cases get
label checks. Add a case for each category whose meaning matters. Empty
groups may still be omitted by the supported `mapNotNull` form. These
rules do not constrain display order, translation or which time period
the caller chose.

Try `dart run example/regressions.dart` in a checkout. It checks the
same swap with and without the label clauses.

## Models and imports

Use an explicit synchronous `List<T>` return type and named, typed fields.
For totals, construct each output directly with a primary constructor or
a simple constructor with `this.field` parameters. Pur follows positional
and named arguments, including direct forwarding of `super.field` into a
primary constructor. Computed getters and arbitrary constructor bodies
are outside this model.

The CLI and builder load direct, unprefixed imports from the same package's
`lib/` for totals and indexed fields. Use plain relative or `package:`
imports without combinators. Imports with `show`, `hide`, conditional
branches, re-exports, parts of a sealed family and cross-package lookup
are outside this check. The builder tracks the files it reads, so a change
to constructor parameter order or variant declarations triggers a recheck.

For an in-memory check, supply the model text by exact import URI.

```dart
final report = checkContracts(
  source,
  imports: {'models.dart': modelsSource},
);
```

The same argument is available on `PurVerifier.check`. Only the main
source's contracts are checked. Include imported files in the scan to check
their own rules.

## What still needs tests

The checks concern normal returns, stable field reads and unmodified input
lists. They assume well-typed code, ordinary non-overridden model fields,
pure callbacks and constructors, stable keys, disjoint declared variants,
and the documented behavior of collection operations. Extension methods
are recognized by spelling. The checker cannot rule out a custom operation
with a different implementation or dynamic dispatch to another helper.

A sum rule checks preservation of integer contributions. It assumes
intermediate totals fit the target integer range. Unlike the scalar
arithmetic checker, it does not prove a bound on an unbounded fold.
Test large inputs, exceptions, aliases, cancellation and upstream filters
at their own boundaries.

Keep a test with different amounts for every channel, including empty groups and repeated
values. A report also needs independent tests for the correct date range,
time zone and inclusion policy.
