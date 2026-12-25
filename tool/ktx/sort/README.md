# Total correctness of the KTX 2.2.1 stable sort

[Machine-checked proof](Sort.dfy) · [Dart to Dafny translation](lower.dart) · [Tests against KTX](sort_test.dart) · [Published implementation](https://github.com/glynskyi/ktx/blob/2.2.1/lib/src/collections/internal.dart#L72)

**For every finite input and every terminating, consistent total preorder,
the modeled sort terminates and returns a stable permutation of the input.**
The proof checks all input lengths by induction. The native implementation
also needs the index arithmetic and allocation assumptions below.

### The postcondition

Number the input **occurrences** from zero. Even two references to the same
object get different numbers. Let `p[i]` be the input position of the item
at output position `i`. The theorems `SortUnder` and `StableSortBy` establish

- `p` contains every integer in `[0, n)` exactly once. The result has length
  `n` and `result[i] == input[p[i]]`. The multiset of payloads is preserved.
- For every `i < j`, the chosen comparison of `p[i]` with `p[j]` is nonpositive.
  When it is zero, `p[i] < p[j]`. This covers all pairs, including ties
  spanning different merge runs.
- For key sorting the selector trace is exactly `[0, 1, …, n-1]` on normal
  completion. Keys may be null. Null comes first in ascending order and
  last in descending order. Reversing the key order preserves the order
  of occurrences with equal keys.

For instance, take input `[A₂, B₁, C₂, D₁]` with subscripts denoting keys.
Ascending order requires `[B₁, D₁, A₂, C₂]`. Replacing the result with
`[B₁, B₁, A₂, C₂]` retains sorted keys but loses D. Swapping B and D retains
every item but breaks stability. Separate postconditions reject both.

## Reproduce

Use the Dart SDK specified by Pur and the binary distribution of
[Dafny 4.11.0](https://github.com/dafny-lang/dafny/releases/tag/v4.11.0)
with its bundled Z3. Set `DAFNY` to the executable if it is outside PATH.
Run the following in a Pur checkout. Pick an unused report directory.

```sh
dart pub get
dart test tool/ktx/sort/sort_test.dart
dart run tool/ktx/sort/check.dart --mutations --out=build/sort-proof
```

The driver locates the pinned `ktx` package. To check a separately unpacked
release, append `--root=/path/to/ktx`. CI uses the official 2.2.1 archive
with a pinned SHA-256 digest. The driver writes a generated `Sort.dfy`,
verification logs, per-batch CSV results and `report.json`. The report
lists the source locations, substituted instructions and rejected mutations.
Only successful verification of the full program and byte-for-byte agreement
with the reviewed proof file count as a pass. A timeout, warning, missing
solver, unknown result or resource limit fails the check.

To recheck just the mathematical model run

```sh
dafny verify tool/ktx/sort/Sort.dfy --cores 2 --verification-time-limit 60 --resource-limit 8000000
```

Run the Dart driver when changing the source. It also checks the translation
and the public entry points. The tagged lines in the proof file show the
actual instructions derived from Dart.

To check the stability of the `Seed` proof under different solver seeds, run

```sh
dafny measure-complexity tool/ktx/sort/Sort.dfy --filter-symbol=Seed. --cores 2 --verification-time-limit 60 --resource-limit 8000000 --random-seed 10 --mutations 20
```

This varies the verification conditions presented to the solver for the
same source. The slice equalities in `Seed` make the step from the unchanged
suffix at `start` to the suffix at `end` explicit. The Dart driver's
`--mutations` option separately checks six changes to the implementation.

## How the proof fits together

| Part of the proof | Invariant or conclusion |
| --- | --- |
| `Lawful`, `Below`, `Represent`, `SameBranch` | Give each item the number of occurrences strictly below it. A strict comparison gives a proper subset of the larger item's lower set. Ties give identical lower sets. The sign of every comparison is therefore preserved. |
| `Run`, `Earlier` | Each run is a permutation of one contiguous input interval. Every pair is ordered lexicographically by rank and original position. |
| `Insert`, `Filled`, `InsertionRun` | Before the hole the prefix is unchanged. After the hole the shifted elements are exactly the previous suffix, each with a strictly larger key. Filling the hole restores every occurrence. The distance to the left end decreases. |
| `Seed`, `Blocks`, `Extend` | The completed prefix consists of full insertion runs until the final, possibly shorter run. The untouched suffix still contains its initial occurrences. |
| `Merge`, `Frontier`, `Take` | Every written occurrence precedes both unread tails. The three multisets together are exactly the two original runs. A step takes the smaller head, preferring the earlier occurrence on ties. The unwritten length decreases. |
| `Boundary`, `Finish`, `Copy` | Already ordered runs can skip comparison of individual heads. After an active merge one tail is empty. The two range copies write the exact remaining suffix, even if the second run is absent. |
| `MergePass`, `StableSort` | Every pass writes complete adjacent runs to a separate buffer. Their width doubles until one run spans the list. The old scratch contents are arbitrary. Both the cursor and width loops have decreasing variants. |
| `RebasePut`, `RebaseCopy` | A local update or range copy on a run slice agrees with the corresponding absolute operation, preserving both outside regions. |
| `Stable`, `Project`, `Preserve` | The position permutation transports any payload sequence, preserving multiplicities. Total functions on indices describe arbitrary inputs over their finite index range. |
| `Orientation`, `Transfer`, `StableSortBy` | The cached key comparison agrees with the directed ranks. The index sort calls the proven kernel. The scatter reads the original snapshot at each proven valid index. |

The ranks and position labels are proof devices. The Dart implementation
only needs its actual comparison results. Descending order swaps comparison
arguments. Even the most negative native integer is a valid comparison result.

## What connects the proof to Dart?

[Surface](../source.dart) parses the archive with the Dart analyzer. The
[header lock](../surface.lock) fixes the declarations, imports, defaults and
receiver types. [Closed schemas](schema.dart) compare all executable tokens
of both kernels, including loop nesting, call sites and evaluation order.
Unsupported source edits stop translation. [SortProgram](lower.dart)
reconstructs the tagged instructions from the AST, including branch tests,
index writes, increments, range copies, width changes, swaps and the final
scatter. The first `setRange` saves its start before evaluating the assignment
in its second argument. Reference copies and scratch buffers use sequence
snapshots. The statically known loop boundaries become method calls with
slice preconditions. Dafny checks those preconditions, invariants,
postconditions, indexing and termination with Z3.

The translation accounts for 20 declarations, of which 13 are public sorting
entry points. The proof checks the kernels. The driver verifies the exact
delegations of the wrappers separately.

| Public declarations | Effect |
| --- | --- |
| `sortedWith`, `sorted`, `sortedDescending` | Sort a fresh snapshot with the selected, natural or reverse comparator |
| `sortWith`, `sortDescending` | Commit the stable ordering to the receiver |
| `sortedBy`, `sortedByDescending` | Sort a fresh snapshot using cached nullable keys |
| `sortBy`, `sortByDescending` | Write the permutation back to the receiver |
| `sortTo` | Append to the destination and sort the concatenation. Existing destination entries win ties with appended entries. |
| Three `with_collection.dart` adapters | Forward `sortedWith`, `sortedByDescending` and `sortByDescending` to the corresponding extensions |

### Exceptions

The total-correctness theorem covers normal execution. The separate Dart AST
check locates every use of the original list. Before the final `setAll` or
scatter, the kernels only read it or make snapshots. User calls, including
the sort on indices, precede this commit. With non-interfering callbacks
and ordinary lists, a throwing comparison or selector leaves the original
list unchanged. The deprecated `sortTo` has already appended its source when
a comparison throws. The runtime tests check these distinctions. There is
no rollback guarantee for a failing custom list setter or a callback that
mutates the receiver itself.

### Assumptions and trusted code

- A finite, stable iteration order and normal Dart list operations. The
  target supports all required writes. The two scratch buffers do not alias.
  The source and destination of `sortTo` are independent. Allocation succeeds.
- Comparisons terminate, their signs are consistent with a total preorder
  and no callback, override or concurrent writer changes the data or order
  during sorting. For key sorting, selector outputs are recorded once, in
  order. Non-null keys implement a mutually compatible comparison.
- Indices use mathematical integers. `Fits` proves a sufficient native
  bound of `n <= 3074457345618258602` for the largest stride additions.
  Physical limits on allocation are separate.
  A JavaScript build needs exact arithmetic for all intermediate indices.
- The trusted boundary includes Dart parsing, the restricted translation,
  the manual mapping of array operations and callback effects to sequences,
  the meaning of SDK operations, Dafny, Boogie and Z3. The compiler, runtime,
  arbitrary user comparators and the translator itself have no machine-checked
  semantic equivalence proof here. The proof does not establish a time or
  memory complexity bound.

## How this can fail

The positive verification runs without a symbol filter. Each negative control
changes KTX source in memory and checks the corresponding affected declaration.
A genuine failed proof obligation is required. A parse error or exhausted solver
budget is never accepted as a successful negative control.

| Deliberate change | Broken obligation |
| --- | --- |
| Shift equal elements during insertion | Strict movement rule |
| Prefer the right run on equal merge keys | Stable head choice |
| Multiply width by one | Termination |
| Scatter from `elements[index]` | Payload at the sorted input position |
| Reverse the descending comparator arguments | Key orientation |
| Skip the singleton selector as in KTX 2.2.0 | Exact invocation trace |

[Runtime tests](sort_test.dart) independently compute each expected output
position by counting smaller keys and earlier ties. They exercise all binary
key patterns through length nine, irregular run sizes through 1,025,
duplicate references, nulls, extreme comparator signs, copies and in-place
operations. These tests complement the induction proof.
