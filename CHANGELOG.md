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
