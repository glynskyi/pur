## 0.2.0

First release under the name `pur`. The previous package remains available
as `code_contracts` 0.1.0.

- Write `/// @requires` and `/// @ensures` directly. Legacy `@contract` comments still work. Review changes with `--list`, `--write-lock` and `--check-lock`.
- Check same-file enum inputs and results, unique wire codes and strictly increasing scales.
- Verify preconditions at direct calls between checked top-level functions and use checked enum getters in contracts.
- Enforce direct awaits with `@awaits`, including in branches and error handlers. Support `return Success(await call())` and shorthand failure factories in `@on`.
- Compare BLoC state sequences on normal and caught paths with `@emits`.

## 0.1.0

Released as `code_contracts`.

- Check preconditions and postconditions over native integers, booleans and same-file enum getters. Report counterexamples, inconsistent preconditions and potential overflow.
- Check direct call sequences, explicit awaits, BLoC transformer registrations and typed repository error handlers.
- Add a CLI with JSON diagnostics, a Dart source API, a cache-only build_runner builder and 14 examples.
