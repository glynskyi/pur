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

## Scalar calls

Loop and list state proofs use verified summaries automatically. An
annotated function forwarding a loop result can use that result directly.
For a chain of ordinary integer or Boolean functions, choose `--modular`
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

- Use two top-level functions in one file, or unqualified calls between
  static methods of one class. Give each helper at least one `@ensures`.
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
- Imported functions, dispatch through an object, callbacks, recursion
  and asynchronous work are outside this model. Pur checks marked
  declarations. Test the surrounding UI, real list capabilities,
  external inputs and persistence separately. Run `dart analyze` too.
- As with any abstract proof, an unproved goal may indicate a weak
  specification. An abstract state can include an outcome the present
  implementation never produces. Reproduce the behavior before treating
  it as an application bug.
