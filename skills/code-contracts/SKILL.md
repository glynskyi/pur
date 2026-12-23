---
name: code-contracts
description: Write, test and review code_contracts directives in Dart and Flutter. Use for static postconditions, repository error policies, awaited call order, or BLoC event transformer checks when adopting or maintaining this package.
---

# Use code_contracts

Start from a requirement, existing test, or documented caller expectation. Pick a regression the team wants to catch. Keep behavior changes separate from contract adoption. Check the project's SDK manager and installed version. For a new dependency use `dart pub add dev:code_contracts` or the Flutter equivalent.

## Choose the narrowest check

Put one `/// @contract` line per clause in the declaration's documentation, above annotations.

- For a synchronous function with explicit `int` or `bool` inputs and output, use `requires` for caller assumptions and `ensures` for guarantees over the inputs and `result`. Bounds should come from the domain. Check both the range and at least one relationship that would reject a constant implementation. Conditions may use comparisons, boolean operators, linear integer expressions and ternaries. Use final locals, branches and returns. Same-file enum getters can use `index` and `this == .member`.
- For a method that should complete its write before notifying, use `/// @contract sequence await store.save -> notify`. The named direct calls must match in order and count on every normal exit. An early return is a path too. Separate checked steps into eager locals or statements. Avoid rewriting valid concurrency just to satisfy a sequence.
- For a direct `Bloc` subclass, put `/// @contract transformer Edit sequential` on the class to protect one `on<Edit>` registration in the constructor. The other policies are `restartable`, `droppable` and `concurrent`. Check that event handlers await their work separately.
- For a repository, use `/// @contract on TimeoutException from api.fetch -> return Failure`, `-> throw ServiceUnavailable` or `-> rethrow`. Use a single outer try, a directly awaited call and explicit typed handler exits. Respect the existing error model. Other failures may escape.

## Verify

Run `dart analyze`, `dart run code_contracts --require-contracts <path>` and the relevant tests. For a counterexample, reproduce the inputs in a test and compare the actual specification with the implementation. Diagnose overflow at the intermediate operation. Avoid strengthening preconditions merely to hide a failure. Treat unsupported or inconclusive output as an open question.

When practical, check a deliberately wrong version in an isolated copy or pass a modified string to `checkContracts`. Expect the relevant diagnostic and verify the original still passes. Preserve other edits. Report the clauses covered, assumptions, and unverified behavior. The checker uses source syntax, assumes ordinary Dart core types, and does not audit every caller or resolve all possible exceptions.
