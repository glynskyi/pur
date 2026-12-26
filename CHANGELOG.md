## 0.20.0

- Write a collection comprehension in [`@law`](doc/laws.md) to check a
  transformation. Pur derives the expected and implemented equations
  independently and reports differences in the domain, guard or output.
- Bind project-specific laws to Dart declarations and loop annotations with
  `LawBinding` and `LoopLaw`. A trusted project verifier can pass its
  discharged proofs to `checkContracts`, `PurVerifier.check` or `runPur`.
  Missing models, stale declarations and unmatched annotations fail the check.
- Try the [list and map example](example/laws.dart). No solver installation
  is required for these collection laws.

## 0.19.0

- Check which replies can lead to success in an async handler or Result
  adapter with `@success Saved from api.save when reply.accepted`. Verify
  throw guards, null checks, integer ranges and an explicitly selected
  extension getter across files. The built-in checker, Z3 and cvc5 use
  the same proof obligations.
- Inspect `successProofs` in the CLI, builder and Dart API. An insufficient
  guard can produce a symbolic `reply` on a `success_unproved` issue.
- Follow input arguments through nested request constructors. Try the
  [confirmed write example](example/confirmation/lib/workflow.dart) and
  [replay guide](doc/success.md).

## 0.18.0

- Check what a BLoC or a Result adapter does when a named await fails
  several files away. Use `@on api.read -> emit(Failed(error))`,
  `-> return Failed(error)` or `-> rethrow` alongside a local `@sequence`.
  The existing typed `@on Type from call` rule remains available.
- Follow `Future<T>` replies through a captured return or `return await`.
  Support forwarding a field such as `event.id`. Reject dropped awaits,
  nontransparent catches and changed error or stack arguments.
- Inspect `failureProofs` in CLI and builder reports for the source, path to
  the failure, skipped operations and handler. Try the
  [catalog example](example/catalog/lib/inventory.dart) and read the
  [scope and assumptions](doc/failures.md).

## 0.17.0

- Check calls across libraries under one package's `lib/`. Verify imported
  scalar, loop and list helpers from source and report `calleeUri` on
  imported calls. Relative and `package:` imports can use prefixes and filters.
- Trace a BLoC handler through a use case and a repository with
  [expanded sequences](doc/composition.md#checking-a-workflow-across-files).
  Use `@sequence from` to select an implementation explicitly. The check is
  conditional on that dispatch choice and covers normal completion.
- Inspect `sequenceProofs` in CLI and builder reports. Nested failures show
  the path to the failed dependency. A change to a repository can invalidate
  a caller's build even when the repository passes in isolation.
- Try the [four-file example](example/order_flow/lib/order_bloc.dart)
  with `dart run pur --json example/order_flow/lib/order_bloc.dart`.

## 0.16.0

- Verify direct calls between same-file functions and between static methods
  of one class. Check the helper independently, prove its preconditions at
  the call and use its guarantees to check the caller.
- Compose loop proofs, return values and in-place edits. Each call gets its
  own `old` snapshot. Occurrence positions compose across permutations, and
  growability requirements propagate to callers.
- Use `--modular` for scalar calls, `modular: true` with the Dart API or
  builder, and `callProofs` for source locations and contract counts.
- See the [guide](doc/composition.md) and [queue example](example/checked_calls.dart).

## 0.15.0

- Check changes to a single list parameter against its entry state with
  `old(xs)`. Model indexed assignments, saved elements, `removeAt` and
  `insert`, including argument evaluation and the length at insertion.
- Prove `permutation(xs)` for all input lengths by tracking occurrences.
  Use `originalIndex(xs[i])` to distinguish equal values or repeated references.
- Check every continuing path of a mutating loop, including nested loops
  and `continue`. Inspect `ContractReport.listProofs` in Dart, the CLI or
  the builder for checked operations and growability assumptions.
- See the [proof guide](doc/list_state.md), [list updates](example/list_state.dart)
  and [two-pointer partition](example/partition.dart).

## 0.14.0

- Verify your own `while` and counted `for` loops with `// @invariant`.
  Check initialization, preservation, index bounds, integer overflow and
  postconditions on every return. Infer a decreasing measure from a comparison
  or write `// @decreases`. Cover nested loops, `break` and `continue`.
- Describe all elements in a processed range with `forall(lo, hi, (i) => ...)`.
  Check read-only lists and comparisons of final fields. See the
  [loop guide](doc/invariants.md) and [examples](example/invariants.dart).
- Inspect `ContractReport.loopProofs`, CLI `--json` and build_runner reports.
  The built-in Dart solver replays integer refutations. Z3 and cvc5 can
  check the same obligations.
- Extend selection and exchange sort recognition to scans starting at the pivot.

## 0.13.0

- Prove ordered permutations with `@ensures sorted(items)`. Add `stable: true`
  for ties, `descending: true` to reverse the order or supply a comparator,
  integer key function or final integer field.
- Infer loop invariants for supported insertion, bubble, exchange and
  selection sorts. Check index bounds, progress and preservation of each
  occurrence. Diagnose missing passes, duplicate writes and tie reversals.
- Check SDK sort wrappers separately. Verify an original-index tie breaker
  when stability is required. Inspect `ContractReport.sortProofs` or CLI
  `--json` for the rule and any reliance on the SDK sorting contract.
- See the [sorting guide](doc/sorting.md) and
  [runnable examples](example/sorting.dart). The built-in checker needs no
  external solver.

## 0.12.0

- Prove counts, bounded sums, folds and nonempty reductions by induction
  over integer lists. Report an unproved induction step separately from
  a concrete counterexample.
- Check `@ensures calls(selector) == length` and limits on direct repository
  calls. Follow early returns, collection loops and one local or imported
  callback helper.
- Generate Dart or Flutter tests from supported counterexamples with
  `dart run pur --generate-regressions`. The CLI preserves existing tests
  and reports their paths in JSON. The API exposes `ContractIssue.counterexample`.
- See [the examples](example/reductions.dart), [the guide](doc/induction.md)
  and the [KTX regression](https://github.com/glynskyi/pur/tree/main/tool/ktx#one-contract-two-implementations)
  found with one contract across two releases.

## 0.11.0

- Check ordered integer list results with a comprehension in `@ensures`.
  Compare a filter and projection over any finite input length and report
  a witness for an extra, omitted or incorrect item. Check signed native
  overflow even in unused eager locals.
- Derive collection equations from the Dart AST with `--translate=NAME`
  or `package:pur/translation.dart`. Inspect the input, guard and output
  update for a loop, comprehension or a simple `where` / `map` pipeline.
- See [the translation guide](doc/translation.md) and the
  [page number example](example/collections.dart).

## 0.10.0

- Compare the storage keys, accessor types and store used by two repository
  members with `@ensures sameKey(load, save)`.
- End `@sequence` with `return fresh` to require a previously captured
  value. Use `(rows) => rows.contains(fresh)` to require that value in
  a batch write, even on an empty cache.
- Follow an explicit callback boundary with
  `@awaits lock.synchronized -> store.put`.
- Add a runnable [offline reading list](example/cache.dart) and a
  [read-after-write test guide](doc/repositories.md#a-read-after-write-test).

## 0.9.0

- Check `@ensures latest(Search)` and `@ensures latest(Track, Poll)` on
  BLoCs. Locate stale emissions after awaits, including fallbacks and
  exceptions. Check for early exits that invalidate a pending request.
- Follow direct handlers and one level of event dispatch. Recognize a
  restartable subscription or a shared request number checked after
  suspension. Reject hidden or conditional transformer imports.
- Add a [parcel tracking example](example/events.dart) and two runnable
  regressions. See [the verification guide](doc/verification.md#latest-request-wins)
  for supported paths and limitations.

## 0.8.0

- Check chronological comparisons on `DateTime` inputs in value contracts.
  Compose verified predicates to check adjacent time windows.
- Check `@ensures result == rows.where((r) => start <= r.at && r.at < end)`
  against the returned filter. Report a missed or extra item at the
  predicate and prefer a counterexample at a named boundary.
- Model Jiffy comparisons at default precision, including `isBetween`. No
  Jiffy dependency is required to run Pur.
- Add a [shift example](example/intervals.dart) and a runnable regression
  that loses a scan at the start of a shift.

## 0.7.0

- Check a named `when` or `maybeWhen` callback with `@ensures case`. Match
  fields of its payload even when the callback parameter is renamed.
- Follow one variant through a returned list, including `whereType`, `map`,
  `nonNulls`, `mapNotNull` and supported collection extensions. Diagnostics
  identify the caller and the failing switch in a directly imported mapper.
- Require a final `return View(...)` in `@sequence`. Match ordered spreads,
  addition and a chained receiver. Allow conditional setup before a final
  `try` and wrap long calls across documentation lines.
- Add runnable cases for missing parcels and events at midnight.

## 0.6.0

- Check group labels alongside totals. A rule such as
  `@ensures case Online() => Revenue(channel: .web)` catches swapped groups
  and a summary that stores a fixed label.
- Check strings and enum members in `@ensures case`. Verify direct type
  guards on a single input, including a retry route on a mapped view.
- Add an executable regression demo in `example/regressions.dart`.

## 0.5.0

- Check list lengths, labels such as `result[i].slot == i + 1`, and
  conservation of integer fields with `result.sum(total) == rows.sum(amount)`.
- Verify supported maps, grouped sums, sealed variants and nested reports.
  Use the built-in solver, Z3 or cvc5 to find keys missed by counted loops.
- Read model declarations from direct local imports in the CLI and
  builder. In Dart code, pass source text via the optional `imports` map.
- Add four collection examples and a guide to assumptions and limitations.

## 0.4.0

- Bind call results in `@sequence`, match nested and named arguments, and
  continue long rules with `/// ->`. Existing bare call names still work.
- Check the normal path of a final try block with `@sequence try`. Track
  explicit `yield` steps in cache-first `async*` streams.
- Check switch arm mappings with `@ensures case Failure() => RetryView(reason)`.
  Report missing cases, dropped values and substituted fields. Match
  shorthand factories such as `.ready(value)` in arms and call arguments.
- Add tested repository, stream and BLoC examples. These structural checks
  work without an external solver.

## 0.3.0

- Choose `--solver=builtin` (default), `z3`, `cvc5` or `auto`. Reuse an external process for a scan through the new `smtlib` package. The default CLI and synchronous API still run without installed solvers.
- Verify products of two variable integers with Z3 or cvc5. Check native intermediate overflow, return a concrete counterexample when available and fail on unknown results, timeouts or invalid solver output.
- Use final `int` and `bool` fields declared in a primary constructor as inputs to a checked instance getter.
- Add the asynchronous `PurVerifier` API, solver options for the cache-only builder and CLI JSON fields `solver` and `queries`.

## 0.2.0

- Write `/// @requires` and `/// @ensures` directly. Legacy `@contract` comments still work. Review changes with `--list`, `--write-lock` and `--check-lock`.
- Check same-file enum inputs and results, unique wire codes and strictly increasing scales.
- Verify preconditions at direct calls between checked top-level functions and use checked enum getters in contracts.
- Enforce direct awaits with `@awaits`, including in branches and error handlers. Support `return Success(await call())` and shorthand failure factories in `@on`.
- Compare BLoC state sequences on normal and caught paths with `@emits`.

### Initial capabilities

- Check preconditions and postconditions over native integers, booleans and same-file enum getters. Report counterexamples, inconsistent preconditions and potential overflow.
- Check direct call sequences, explicit awaits, BLoC transformer registrations and typed repository error handlers.
- Add a CLI with JSON diagnostics, a Dart source API, a cache-only build_runner builder and 14 examples.
