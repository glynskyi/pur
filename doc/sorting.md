# Proving a Dart sorting function

A list of jobs is sorted by priority. A job may still disappear, appear
twice, or jump the queue ahead of an earlier job with the same priority.
A sorting contract can catch all three errors.

Add one line to a synchronous function or method. Run
`dart run pur --require-contracts --json lib` or use the regular builder.
The built-in verifier runs in Dart. There is no app import or solver setup.

| Contract | Intended order |
| --- | --- |
| `@ensures sorted(xs)` | Ascending `List<int>` |
| `@ensures sorted(xs, descending: true)` | Largest first |
| `@ensures sorted(items, compare, stable: true)` | Comparator order, preserving ties |
| `@ensures sorted(rows, by: rank)` | Integer returned by the `rank` parameter |
| `@ensures sorted(rows, by: (r) => r.rank)` | Final integer field of a model |

Each contract requires an **ordered permutation**. Every input occurrence
appears exactly once, including repeated references. `stable: true` adds
the requirement that tied occurrences keep their relative input order.
`descending: true` only reverses unequal keys. Both flags default to false.

## A queue with ties

```dart
/// @ensures sorted(queue, by: priority, descending: true, stable: true)
List<T> dispatch<T>(List<T> queue, int Function(T) priority) {
  final items = [...queue];
  for (var i = 1; i < items.length; i++) {
    final ticket = items[i];
    var hole = i;
    while (hole > 0 && priority(items[hole - 1]) < priority(ticket)) {
      items[hole] = items[hole - 1];
      hole--;
    }
    items[hole] = ticket;
  }
  return items;
}
```

For input `A₁, B₃, C₃` the required output is `B₃, C₃, A₁`. Try these
edits separately in [the runnable example](../example/sorting.dart).

| Edit | Why the check fails |
| --- | --- |
| Change `<` to `<=` | C overtakes B. Pur reports `sort_stability`. |
| Write `ticket` instead of `items[hole - 1]` during the shift | An occurrence disappears. Pur reports `sort_permutation`. |
| Change `hole--` to `hole++` | The distance to the lower bound may grow. Pur reports `sort_progress`. |
| Start `i` at 2 | The first pair can remain unordered. Pur reports `sort_coverage`. |

## What Pur infers

Pur reads the Dart AST. It normalizes counter names, offsets, update
operators and length expressions to a pass number and a step within the
pass. It checks bounds and signed native arithmetic for an arbitrary length,
including intermediate expressions. The comparison step tracks two distinct
occurrences through local reads, branches and writes. The negative, zero
and positive signs exhaust the possible orderings. A comparator can return
any integer of the required sign. Testing `compare(a,b) == 1` is insufficient.

The verifier then checks the hypotheses of one of these induction rules.
The loops need no manual invariant annotations.

| Rule in JSON | What carries from one pass to the next |
| --- | --- |
| `insertion` | The prefix is ordered. The next item travels left by adjacent exchanges or through a moving hole. Each continuing step reduces the distance to the start. Only an ordered pair permits an early exit. |
| `bubble`, `bubbleReverse` | Each pass moves an extreme to its final position. A pass can keep scanning the already ordered part. |
| `exchange`, `exchangeReverse` | A fixed endpoint keeps the best candidate through immediate swaps with each remaining item. |
| `selection` | The selected index is a minimum of the scanned window. One swap puts that occurrence in its final position. |

An insertion loop may use `while (j > 0 && ...)` or a counted inner loop
with a conditional `break`. Bubble and exchange passes must finish the
unfinished region. Selection uses an index initialized at the start of the
remaining suffix, a forward scan with a conditional index update and a final
swap. A selection or exchange scan may start at the first unsorted item
itself (`j = i`) or at the next one. Selection and non-adjacent exchange cannot promise stability in
general. Selecting the 1 in `A₂, B₂, C₁` by swapping it with A puts B before A.

## Sorting via the SDK

The [Dart List.sort contract](https://api.dart.dev/dart-core/List/sort.html)
allows arbitrary tie order. A direct `xs.sort()` can establish `sorted(xs)`
by that library contract. Asking for `stable: true` produces
`stability_unproved`. A useful way to specify a stable SDK wrapper is to
sort records with the original position as a secondary key.

```dart
/// @ensures sorted(items, compare, stable: true)
List<T> ranked<T>(List<T> items, Comparator<T> compare) {
  final pairs = items.indexed.toList();
  pairs.sort((a, b) {
    final order = compare(a.$2, b.$2);
    return order != 0 ? order : a.$1.compareTo(b.$1);
  });
  return [for (final pair in pairs) pair.$2];
}
```

Pur verifies the index pairing, the comparator for every possible key and
position relation, and one-to-one projection of the sorted payloads.
On ties it requires the original index order in both sort directions.
An explicit `[for (var i = 0; i < items.length; i++) (i, items[i])]` works
as well. Both `indexed` and `listSort` rely on the SDK returning an ordered
permutation. This dependency is visible as `usesSdkSort: true`.

## Reading the result

Check `passed` for the entire scan. The CLI includes `sortProofs` when a
sorting clause succeeds. Each entry describes one proof. A failed
declaration can still have other successful clauses.

```json
{
  "path": "lib/dispatch.dart",
  "declaration": "dispatch",
  "input": "queue",
  "rule": "insertion",
  "inPlace": false,
  "stable": true,
  "descending": true,
  "usesSdkSort": false
}
```

The same entries are available as `ContractReport.sortProofs` from
`checkContracts` and `PurVerifier.check`. A failed proof reports the
relevant source line. A failed obligation may describe an abstract step.
It does not necessarily give an input for `--generate-regressions`.

## Scope of the proof

- Use one non-null `List<T>` parameter. Return `void` or the modified input
  for an in-place sort. To sort a copy, start with a single spread,
  `toList()` or `List<T>.of(items)` and return the copy.
- Use natural integer order, a `Comparator<T>` or `int Function(T, T)`
  parameter, an `int Function(T)` key parameter, or a single final `int`
  field. For a field, declare the model in the file or a direct local
  import. Pass imported sources to the Dart API using `imports`.
- Use a counted `for` or a local cursor followed by `while` with a single
  unit update at the end. Use ordinary local variables, direct indexed
  writes and side-effect-free comparisons. Unexpected effects, arbitrary
  helpers, recursion, partition-based quicksort and merge buffers need
  other proof rules. Unsupported code fails the check.
- Use well-typed Dart with ordinary unshadowed core types, a finite
  list, valid writable targets, successful allocation and exact index
  arithmetic. The checker models signed 64-bit indices. Test platform
  limits separately. Comparisons must terminate and define a consistent
  total preorder. Key reads must be deterministic and callbacks must not
  modify the data. The proof covers normal execution. It does not check
  comparator implementations, exception recovery, callback counts or costs.
- The [Dafny theorems](https://github.com/glynskyi/pur/blob/main/tool/sort/Rules.dfy)
  verify the induction rules over unbounded mathematical lengths in Pur CI.
  Run `dafny verify tool/sort/Rules.dfy` with Dafny 4.11.0 from a checkout.
  The Dart verifier checks the concrete source against these rules. Dart
  parsing, the reduction from the AST, the decision engine and SDK semantics
  are trusted. The separate [KTX proof](https://github.com/glynskyi/pur/tree/main/tool/ktx/sort)
  also covers merging, cached nullable keys and exact selector counts for
  its specific implementation.
