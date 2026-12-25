# Cross-checking accepted implementations

From the repository root, run `dart run tool/mutations/run.dart loop`.
Use `loop firstAbove` as a quoted argument to isolate the search example.
Use `dart run tool/mutations/run.dart list` for swaps, reversal, increment,
moves and two-pointer partition. Omit the prefix to include the sorting algorithms.

The loop suite keeps the preconditions and postconditions fixed. It edits
the body and user invariants, once and in independent pairs. For each
variant it asks Pur to prove the contract. It then compiles accepted
programs and a control sample of rejected ones. Ill-typed Dart variants
are excluded from execution.

The runtime checks compare the transferred count with its input, a search
with `indexWhere` and ordered equality with a pairwise comparison. A loop
budget catches stalled updates. The suite prints a failing program and
its input if any accepted implementation disagrees with its reference on
the tested domain. This is a finite test of the verifier. Induction in
Pur itself uses arbitrary loop states.
