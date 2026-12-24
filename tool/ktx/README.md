# Checking KTX 2.2.1 with Pur, Z3 and cvc5

[Browse the contracts by function](coverage.md) · [KTX on pub.dev](https://pub.dev/packages/ktx/versions/2.2.1) · [Fix in 2.2.1](https://pub.dev/packages/ktx/versions/2.2.1/changelog)

KTX 2.2.1 calls a sorting selector once per item, including when a list
has just one element. This release is the default target.

```dart
var calls = 0;
final result = [42].sortedBy((item) {
  calls++;
  return item;
});
print((result.single, calls)); // (42, 1) in 2.2.1
```

The [shared helper in 2.2.1](https://github.com/glynskyi/ktx/blob/2.2.1/lib/src/collections/internal.dart#L131)
evaluates the singleton's key before returning. A throwing selector now
propagates its exception. Six entry points reach the helper, including
two adapters in `with_collection.dart`.

In [2.2.0](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/internal.dart#L131)
the same example printed `(42, 0)`. A regression test reinstates that
early return in memory while keeping the 2.2.1 contract. Pur finds the
counterexample `n=1, result=0`. A separate test runs the published code to
check the call count and exception behavior.

The [total correctness proof of sorting](sort/README.md) connects insertion,
merge passes, termination, cached keys and the final permutation. It runs
separately from the inventory below. The checker reads the published Dart
source and verifies the resulting annotated model with Dafny and Z3.

This study checks **specific mathematical models with an explicit trust
boundary**. It covers the entire API inventory. It does not certify every
behavior of the Dart program. A shared AST translator derives equations
for 22 implementations. People wrote the remaining rules and chose the
invariants and specifications. The solvers check their formulas. A missing premise, an
incorrect reduction or an incomplete specification can still hide a defect.

## One contract, two implementations

[regression.dart](regression.dart) uses the ordinary Pur CLI independently
of this study's mathematical models. In temporary copies of the two published
packages it adds the same comment above `KtxIterableSort.sortedBy`.

```dart
/// @ensures calls(selector) == length
```

The public method copies the input to a list. Pur follows the callback
argument into the imported helper and derives the number of invocations
from its branches and collection loop. No version, helper name or expected
implementation is supplied to the checker.

| Input length | 2.2.0 calls | 2.2.1 calls | Contract |
| --- | --- | --- | --- |
| 0 | 0 | 0 | 0 |
| 1 | 0 | 1 | 1 |
| n ≥ 2 | n | n | n |

The built-in solver, Z3 and cvc5 must agree. The harness requires an
actual assertion failure on `[42]` in 2.2.0, copies the generated test
byte for byte and requires it to pass in 2.2.1. This covers the invocation
count on normal returns. The test for selector exceptions remains separate.

After fetching both packages into your pub cache you can run

```sh
dart run tool/ktx/regression.dart \
  ~/.pub-cache/hosted/pub.dev/ktx-2.2.0 \
  ~/.pub-cache/hosted/pub.dev/ktx-2.2.1
```

The command works with any two unpacked package directories with those
declarations. Source directories remain unchanged. Add `--offline` if their
dev dependencies are already cached.

## Reproduce the checks

Use Dart 3.14, Z3 and cvc5 on PATH. From a Pur checkout run

```sh
dart pub get
dart test tool/ktx/verification_test.dart
dart run tool/ktx/verify.dart --out=build/ktx
```

KTX 2.2.1 is an exact development dependency. No edits to the pub cache are
needed. The default command reads the package selected by the Dart package
configuration. CI also downloads both archives from pub.dev, checks their
SHA-256 digests and compares every name against an independently built Dartdoc
index. The verifier fails on unsupported bodies, missing coverage, cycles
between proofs, solver errors, unknown answers and inconsistent premises.

| Target | Public inventory | Direct SMT obligations | Rejected mutations |
| --- | ---: | ---: | ---: |
| 2.2.1 | 242 / 242 | 587 | 51 |
| 2.2.0 | 242 / 242 | 588 | 51 |

Each solver checks the same obligations. Version 2.2.0 has one
additional obligation establishing the counterexample at length one. Its
verified call count is `n < 2 ? 0 : n`. Version 2.2.1 checks `calls == n`.
The count concerns callbacks that return normally.

The inventory includes 214 methods, 14 top-level functions, 13 properties
and one constructor. It also tracks 28 internal declarations. Of the 242
public members, 194 generate one or more local solver obligations. The
remaining 48 reduce to a primitive, a projection or a call to another
checked member. For example, `KtxTriple.second` selects component two,
and `scan` passes the original arguments to `runningFold`. These reductions
are checked in Dart. A reflexive equality counts as a reduction only.

The KTX specifications and induction rules live in the repository.
The [AST translator](../../doc/translation.md) also ships in Pur. The regular
`PurVerifier` checks 12 clauses on five arithmetic fragments extracted by
the rules. The rest uses a dedicated verification-condition generator in
[proof.dart](proof.dart). The arithmetic fragments, including the upper
bound for a window, are emitted in `arithmetic.dart` for inspection.

## Audit a result

* `report.json` records every member, source location, derived equation or instruction schema,
  dependencies, reductions, hypotheses and conclusions.
* `checks.smt2` contains paired satisfiability queries. For hypotheses H and
  conclusion C, the first must return `sat` for H. The next must return
  `unsat` for H together with `¬C`. The variables range over all values
  satisfying H. The queries do not enumerate a sample of lists.
* `negative.smt2` uses [51 deliberate source changes](challenges.dart) in
  memory. The precondition and the negated conclusion must both be
  satisfiable together. A parse error cannot pass a negative control.
* `coverage.md` links the claims to the published source. R means reduction.
  The checked-in inventory records the 2.2.1 baseline.

To replay the positive solver inputs directly, run

```sh
z3 build/ktx/checks.smt2
cvc5 --incremental build/ktx/checks.smt2
dart run pur --solver=z3 build/ktx/arithmetic.dart
```

To reproduce the historical result, run the verifier against 2.2.0.

```sh
dart pub unpack ktx@2.2.0 --output=build
target=build/ktx-2.2.0
dart run tool/ktx/verify.dart --root="$target" --out=build/ktx-historical
```

The package version selects the expected call count. The implementation
determines the observed count independently. To replay the original
experiment, apply [the fix](selector.patch) to a copy of 2.2.0 and pass
`--singleton-fix`. CI checks the original release, the patched copy and
the published 2.2.1 archive.

## How source and mathematics meet

[The Dart front end](source.dart) parses every Dart file in `lib/`. The
[surface lock](surface.lock) records imports, exports, declared types,
signatures and defaults. For entries marked **AST** in the inventory,
[Pur](../../lib/src/translation.dart) walks the function body, binds local
variables and derives the input, guard and output update. For example, a
collection-for with `?transform(element)` and a loop with a final local,
a null check and `add` give the same solver obligations. No method name
or KTX body template participates in that translation.

The specification is separate. For a list it states which input to read,
which items to keep, and which value or sequence to append. For a map it
specifies the key and value written. Changing a predicate, swapping
callback arguments or losing a projection changes the implementation
terms compared with that specification. The report keeps both sides.

The remaining rules consume a full token sequence, including exceptional
paths and returns. Markers such as `«<|<=»` select a finite operand. The
checker extracts the actual operand and checks the reconstructed tokens.
Each such rule interprets that operand manually. A test replaces all 240
public function bodies and checks each rejection independently. The stored
field and constructor have separate rules.

There is no verified Dart operational semantics here. In particular,
the SMT solver cannot check that a human selected enough invariants or
that the model of an SDK call matches a custom implementation. A passing
result applies to the listed properties under the assumptions below.

| Model | Proof idea |
| --- | --- |
| [Values and comparisons](values.dart) | Compare projections, fallback branches and callback argument order. Carry the first nonzero result through the remaining selectors. |
| [Sequences](sequences.dart) | Use induction over a consumed prefix. Compare length and the item at an arbitrary valid index after appending, skipping or spreading. Fold steps use the prior accumulator as the induction hypothesis. |
| [Maps](maps.dart) | Observe an arbitrary key, its membership, value and insertion position. A null accumulator and an absent key are different states. |
| [Aggregates](aggregate.dart) | Carry the earliest optimal occurrence and its projected key. Require domination of each old occurrence and the candidate. Keep the earlier occurrence on ties. |
| [Search and windows](bounds.dart) | Maintain excluded regions around a shrinking interval. A miss partitions the range at `-result-1`. Clamp the width to remaining space before adding the start, even at the largest VM integer. |
| [Stable sorting](sorting.dart) and [composed proof](sort/README.md) | Give each occurrence its original index. Prove local insertion, merge, tail-copy and run-boundary obligations under lexicographic order by rank and original index. Changing `<=` to `<` loses the left tie and admits a counterexample. |
| [Strings](strings.dart) | Track UTF-16 offsets, delimiter positions, surrogate boundaries, line separators and indentation. The reverse operation uses code points. |
| [Adapters](adapters.dart) | Check receiver, callee and arguments against the corresponding rule. Preserve the target's preconditions. |

## Assumptions and open boundaries

* Use finite, stable inputs with normal SDK iterator, record, list, map,
  set, string and range semantics. Assume successful allocation, valid
  destination mutability and no interference or aliasing between sources,
  writable destinations and per-key buckets. No claim covers infinite
  iterables or adversarial overrides.
* Model callbacks as total and deterministic, with no mutation of the
  inputs or reentrancy. Explicit action traces and the builder's effects
  on its fresh collection are modeled separately. The tests exercise a
  throwing selector. General exception propagation, VM scheduling and
  resource exhaustion are outside the formulas.
* Equality and hashing agree. Comparisons induce a total preorder on the
  values being compared. Binary search requires a sorted half-open range.
  Represent finite orders by ranks. Integers used as opaque value labels
  carry no ordering assumption.
* The target is the native Dart VM. Indices and allocation sizes must fit
  the modeled operations. The inventory's local sorting formulas assume
  at most 2³¹−1 items. The separate [induction proof](sort/README.md)
  works over all mathematical lengths and checks a sufficient bound on
  native index arithmetic. Search and
  window arithmetic use bounds through 2⁶². Linear induction over abstract
  prefixes uses mathematical integers. The JavaScript backend has different
  arithmetic and shift semantics.
* `sum` and `sumOf` require a numeric type that admits its zero. Empty
  `<Never>[]` and an empty `sumOf<Never>` throw a type error in 2.2.1.
  A mathematical integer sum requires every prefix to fit. The VM example
  `[9223372036854775807, 1].sum` wraps to −9223372036854775808.
  Floating-point addition and division are opaque operations. The
  obligations preserve evaluation order and the empty average branch.
  They say nothing about exact real arithmetic or rounding accuracy.
* Random draws obey `nextInt` bounds and the SDK shuffle is a permutation.
  The study checks membership and preservation of occurrences. It assumes
  no particular random distribution. String cuts generally count code
  units. Code-point claims assume well-formed UTF-16. Neither grapheme
  clusters nor Unicode normalization are modeled.

## Reviewing another release

Run `dart run tool/ktx/inventory.dart /path/to/ktx` and compare its output
with `surface.lock`. Review each new or changed declaration, its contracts,
its assumptions and a mutation that would violate the contract. Update
the pin, independent API comparison and both baselines only after review.
The source patterns include KTX code under its [MIT license](LICENSE.ktx).
