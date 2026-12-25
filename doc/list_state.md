# Proving changes to a list

A drag moves one card from position 0 to position 2. Starting at
`[A, B, C, D]`, the expected result is `[B, C, A, D]`. A swap would give
`[C, B, A, D]`. Both results keep all four cards and put A at position 2.
Only the first keeps B before C.

## Choose the guarantee

| Question | Contract |
| --- | --- |
| Did every occurrence survive exactly once? | `/// @ensures permutation(xs)` |
| Which occurrence landed at `to`? | `/// @ensures originalIndex(xs[to]) == from` |
| Was a value incremented exactly once? | `/// @ensures xs[i] == old(xs)[i] + 1` |
| Did an untouched prefix stay in place? | `/// @ensures forall(0, i, (k) => originalIndex(xs[k]) == k)` |
| Did the list shrink by one? | `/// @ensures xs.length + 1 == old(xs.length)` |

`old(xs)` denotes the input list at function entry. It stays fixed through
every loop and branch. Use `old(xs)[i]` to look up an original value with
the **current** cursor. Inside `old(expression)` only input parameters and
a surrounding `forall` binder are visible. For instance, `old(xs[k])` is
valid inside `forall(0, n, (k) => ...)`. A local cursor declared after
function entry belongs outside `old(...)`.

`originalIndex(xs[i])` tracks the input slot of the occurrence now at
position `i`. Even two references to the very same object have distinct
input slots. Reading an element into a local and writing it back carries
that label. Computing a new value such as `xs[i] + 0` gives no proof of
origin. To compare model data instead, use typed final fields such as
`xs[i].name == old(xs)[i].name`.

## A drag with a final destination index

```dart
/// @requires 0 <= from && from < xs.length
/// @requires 0 <= to && to < xs.length
/// @ensures permutation(xs)
/// @ensures originalIndex(xs[to]) == from
/// @ensures forall(from, to, (k) => originalIndex(xs[k]) == k + 1)
/// @ensures forall(to + 1, from + 1, (k) => originalIndex(xs[k]) == k - 1)
/// @ensures forall(0, from, (k) => k >= to || originalIndex(xs[k]) == k)
/// @ensures forall(from + 1, xs.length, (k) => k <= to || originalIndex(xs[k]) == k)
void move<T>(List<T> xs, int from, int to) {
  xs.insert(to, xs.removeAt(from));
}
```

The first two postconditions establish conservation and the destination.
The next two describe the shifted part of the list in either direction.
The last two keep every position outside the affected interval fixed.
An empty interval makes its `forall` true, so the same proof covers
`from == to`. Both indices refer to slots in the original list. A UI that
reports a gap before removal needs to convert its destination first.

Dart evaluates the index argument before the element argument. In
`xs.insert(xs.length, xs.removeAt(from))` the destination therefore uses
the old length. At insertion the list has already shrunk. Pur reports
`index_out_of_bounds`. To move to the end of a nonempty list, save
`final item = xs.removeAt(from)` and then call `xs.insert(xs.length, item)`.

## A custom partition loop

The [partition example](../example/partition.dart) returns a boundary
between readings below a limit and all other readings. At the loop head,
the left prefix and right suffix are classified. The middle remains open.

```dart
// @invariant 0 <= left && left <= right && right <= xs.length
// @invariant forall(0, left, (k) => xs[k] < limit)
// @invariant forall(right, xs.length, (k) => xs[k] >= limit)
while (left < right) {
  if (xs[left] < limit) {
    left++;
    continue;
  }
  right--;
  final value = xs[left];
  xs[left] = xs[right];
  xs[right] = value;
}
```

Either branch reduces `right - left`. After the exchange, the new left
value is still unclassified. Advancing `left` there would skip it. The
invariants and the final cut prove membership in both groups. The separate
`permutation(xs)` postcondition prevents the implementation from discarding
a reading or producing an extra copy. This contract leaves the order within
each group open.

From a checkout run

```sh
dart pub get
dart run pur --json example/list_state.dart example/partition.dart
dart test test/list_state_test.dart
```

The [other examples](../example/list_state.dart) include an exchange, an
in-place reversal and an increment with a signed overflow precondition.
The CLI and build_runner expose `listProofs` on success. A record gives the
input name, distinct operations, whether growability is required and whether
an explicit permutation postcondition was proved. A `false` permutation
flag means this property was not requested. Consult `loopProofs` for the
invariants and termination measures.

## Why an occurrence cannot disappear

Pur models each edit as a new sequence. Reading at a written index yields
the saved value. Reading anywhere else yields the previous value. Removal
and insertion also shift the suffix by one. These rules apply to concrete
positions, symbolic positions and witnesses for range assertions.

For `permutation(xs)`, assign an **arbitrary independent integer weight**
to each input occurrence. The program cannot inspect the weights. A write
subtracts the outgoing weight and adds the incoming one. A saved occurrence
retains its own weight. Manufactured values get fresh independent weights.
Pur checks that the net change vanishes for every choice of weights and
that length is preserved. If any occurrence changed multiplicity, choosing
weight one for it and zero for all others would violate the equation.
Equal payloads cannot mask such a change.

At each mutating loop, Pur forgets the current contents and reasons from
the supplied invariants at an arbitrary iteration. With a permutation
postcondition it also requires every continuing path to preserve the
length and weight change present on loop entry. An intermediate duplicate
during a swap is fine. A missing element carried across iterations may
require a different proof. Early returns check the postconditions directly.
`list_permutation` can therefore indicate an unsupported induction step
even when the final result would be correct.

## Scope

- Use one list parameter and synchronous `void`, `int` or `bool` functions.
  Write `permutation(xs)` or `permutation(xs, old(xs))` as a standalone
  postcondition or loop invariant. Snapshot expressions and
  `originalIndex` also opt into this mode. Every loop still needs an
  [invariant](invariants.md).
- Use direct `xs[i] = value`, `xs.removeAt(i)` and `xs.insert(i, value)`.
  A removal may initialize a saved local or supply the second argument of
  `insert`. Calls to [verified helpers](composition.md) can also update
  the list. List aliases, arbitrary calls, nested side effects and changes
  through another reference are outside the model.
- Assume an ordinary writable list with compatible element types, stable
  field reads and sufficient capacity. Length-changing operations require a
  growable list. Run the analyzer separately. Callers must establish input
  conditions. The checker cannot establish the capabilities of a runtime
  list, custom equality laws, typed-buffer conversion or external effects.
- Use [sorting rules](sorting.md) separately when key order, stability or
  an SDK sort is the goal. The [verification model](verification.md)
  describes solver assumptions and incomplete checks.
