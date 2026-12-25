# Proving a loop with Pur

An invariant is a statement that holds just before the loop tests its
condition, including the first and last tests. A useful one connects the
work done so far to the result your caller needs.

## Start with a quantity that stays constant

Imagine moving units between two counters. The number of units must stay
constant, and every iteration must bring the transfer closer to completion.

```dart
/// @requires units >= 0
/// @ensures result == units
int transfer(int units) {
  var remaining = units;
  var moved = 0;
  // @invariant remaining >= 0 && moved >= 0 && moved + remaining == units
  // @decreases remaining
  while (remaining != 0) {
    remaining--;
    moved++;
  }
  return moved;
}
```

Run `dart run pur --require-contracts lib` in a project with Pur 0.14 or
later as a dev dependency. From this checkout try
`dart run pur --json example/invariants.dart`. Each entry in `loopProofs`
names the declaration and loop, lists the invariants and shows the
measure. `inferred` tells you how Pur obtained it.

1. On entry, `moved` is zero and `remaining` equals the input.
2. Consider **any** two nonnegative counters whose sum is `units`.
   Entering the body means `remaining` is positive. One decrement and one
   increment preserve the sum and stay within the native integer range.
3. The measure is a nonnegative integer on entry to the body and strictly
   decreases on each path back to the condition. That rules out an
   infinite sequence of iterations.
4. On normal exit, `remaining == 0`. The invariant gives `moved == units`.

Delete `moved++` to see `invariant_step`. Delete both updates to see
`no_progress`. No fixed number of iterations is assumed.

## Describe the processed part of a list

A screen caches an ordered list of stops. A rename changes what the screen
prints even if every identifier stays the same. Specify the exact meaning
of an unchanged list, then describe the prefix already compared.

```dart
class const Stop(final int id, final String? name);

/// @ensures result == (a.length == b.length &&
///   forall(0, a.length, (k) =>
///     a[k].id == b[k].id && a[k].name == b[k].name))
bool sameStops(List<Stop> a, List<Stop> b) {
  if (a.length != b.length) return false;
  // @invariant 0 <= i && i <= a.length
  // @invariant forall(0, i, (k) => a[k].id == b[k].id)
  // @invariant forall(0, i, (k) => a[k].name == b[k].name)
  for (var i = 0; i < a.length; i++) {
    final left = a[i];
    final right = b[i];
    if (left.id != right.id || left.name != right.name) return false;
  }
  return true;
}
```

`forall(lo, hi, (k) => p)` means `p` holds for every integer `k` with
`lo <= k && k < hi`. An empty range satisfies it. A mismatch at `i`
justifies the early `false`. Otherwise both equalities extend to the
prefix ending just before `i + 1`. When the loop finishes the prefix
covers both lists. Removing the name comparison breaks the second
equality on the continuing path.

The [firstAbove example](../example/invariants.dart) combines a prefix
property with a returned index. It proves that the item exists, that no
earlier item qualifies and that a `-1` result means the entire list was checked.

## What you can write

- Put one or more `// @invariant expression` lines immediately above each
  `while` or counted `for` in the function, including nested loops. Write
  cursor bounds before the properties that need them. Put `/// @requires`
  and `/// @ensures` above the function. `result` refers to its return value.
  Without a postcondition the checks still cover the loop and its safety.
- For `i < n` Pur uses `n - i`. For `i <= n` it adds one. The reverse
  comparisons work too. Pur uses the leftmost comparison in a conjunction.
  For `!=`, an unconditional loop, or a different measure, supply one
  `// @decreases expression`. A measure must be defined both before the
  body and after each continuing path, including the last update.
- Use synchronous top-level functions or methods returning `int`, `bool`
  or `void`. Inputs are explicitly typed `int`, `bool` or `List<T>`.
  Initialize locals eagerly and use distinct names. By default, only
  scalar locals may change. Supported statements include blocks, `if`, `else`, `return`,
  unlabeled `break` and `continue`. Use separate assignments, `+=`, `-=`,
  `++` or `--`. A `for` updater runs on `continue` and skips `break`.
- Use decimal integers, addition, subtraction, constant scaling, comparisons,
  Boolean equality, `!`, `&&` and `||`. Short-circuit guards apply to list
  bounds too. Code uses signed 64-bit native Dart integers. Pur checks each
  arithmetic result for overflow. Assertions use mathematical integers.
- Read `length`, `isEmpty`, `isNotEmpty`, and elements by scalar index.
  Use `List<int>`, `List<bool>`, `List<String>` or a model with explicitly
  typed final fields in the same file or a direct local import. Use simple
  equality for labels and nullable names. To modify one input list, use
  [list state contracts](list_state.md). You can delegate a step to a
  [verified helper](composition.md). Calls outside that subset, indirect indices,
  nested quantifiers and nonlinear products are outside this mode.
  Use the separate [sorting contracts](sorting.md) for supported in-place
  sorts. A loop directive opts the **whole** declaration into loop checking.

## How to read a failure

| Code | What to inspect |
| --- | --- |
| `invariant_entry` | Does the property already hold before the first guard, even for empty input? |
| `invariant_step` | Which update or branch fails to extend the property? |
| `missing_decreases`, `negative_measure`, `no_progress` | Does every continuing path decrease a nonnegative quantity? |
| `index_out_of_bounds`, `possible_overflow` | Is there a missing guard or a bound the invariant needs to preserve? |
| `unproved_exit` | Do the invariant and exit condition imply the promised result, including early exits? |
| `unsupported`, `inconclusive` | Check the supported syntax and solver limits. These outcomes fail the check. |

An abstract state can satisfy a weak invariant without being reachable
from the actual inputs. Treat it as a clue. Reproduce the behavior before
filing a bug or writing a regression test.

## Proof boundary

Pur generalizes locals modified by the body or updater to arbitrary values
of their type. It keeps entry facts about unchanged inputs, assumes the
invariants at that general head, and checks each continuing path separately.
A `break` leaves with the facts of that path. An early return is checked
where it occurs. A declaration gets proof records only after all of its
obligations succeed.

For each query, a false universal needs a witness in its range. A true
universal supplies instances at relevant indices, including witnesses
and reads made by the program. Equal indices on one input column give
equal values. These implications are sound but incomplete. A missing
instance can prevent a proof. In particular, quantified preconditions
remain assumptions whose feasibility you should check independently.

The built-in solver works on Boolean combinations of linear integer
constraints. It validates satisfying assignments and replays refutations
using integer inequalities and propositional implications. With
`--solver=z3` or `--solver=cvc5` the external solver decides the same
obligations. Pur trusts external unsatisfiability answers.

Run `dart analyze` separately. As in the [verification model](verification.md),
Pur assumes well-typed code, ordinary Dart core types, ordinary list operations with no interference,
stable final field reads, and pure equality that is an equivalence relation. It does
not verify overrides, callers, allocation limits, JavaScript number
semantics or arbitrary user-defined operators.
