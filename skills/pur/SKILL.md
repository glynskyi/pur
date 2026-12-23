---
name: pur
description: Write, test and review Pur contracts in Dart and Flutter. Use when checking business rules, enum mappings, repository error handling, awaited work, BLoC event order and states, or pur.lock changes.
---

# Use Pur

Start from a requirement, existing test, or documented caller expectation. Pick a regression the team wants to catch. Keep behavior changes separate from contract adoption. Check the project's SDK manager and installed version. For a new dependency use `dart pub add dev:pur` or the Flutter equivalent.

## Choose the narrowest check

Put one clause per documentation line above annotations. Use the short spelling such as `/// @ensures result >= 0`. The old `@contract` prefix remains valid.

- For a synchronous function with explicit `int`, `bool` or same-file enum types, use `@requires` for caller assumptions and `@ensures` for guarantees over the inputs and `result`. Bounds should come from the domain. Check both a range and a relationship that rejects a constant implementation. Prefer final locals, branches and linear integer expressions. To verify a direct call between top-level functions, give both functions contracts, keep them in one file and pass every argument.
- For integer enum getters, use `/// @unique` for wire codes and `/// @increasing` for strictly ordered scales. Neither permits preconditions. An enum comparison can refer to verified getters such as `result.rank`.
- In Pur 0.5+, check list shape and conservation independently. For a counted loop use `@ensures result.length == 8`, `@ensures result[i].slot == i + 1` and `@ensures result.sum(total) == rows.sum(units)`. Give the input key its real domain with `@requires rows.every((r) => 1 <= r.slot && r.slot <= 8)`. Test the final key, empty groups, repeated inputs, wrong labels and changes in imported models. Avoid deriving the domain from a possibly incorrect loop limit.
- For a nested sum such as `result.sum(groups.total)` give the same-file helper an independent total contract. Check actual callbacks, overflow and dispatch separately. See `doc/collections.md` in the Pur repository for the supported shapes.
- In Pur 0.6+, protect group labels alongside the sum on a sealed family. Add `@ensures case Online() => Revenue(channel: .web)` for each important variant. Name the stored field even for a positional constructor. Swap two `whereType` selections to test the rule while keeping the total unchanged.
- In Pur 0.6+, check a direct mapping with `@ensures case Online() => .web` or `@ensures case RetryView() => '/catalog/retry'`. For a type guard, check the exact type at this layer. Exercise the original input and an already mapped value separately to find failures masked by an earlier filter. Keep deliberate regression probes outside the passing suite.
- In Pur 0.7+, trace one required variant through a feed. Put `@ensures case shipped() => Shipped(orderId, tracking)` on the decoder's `when` or `maybeWhen` callback and `@ensures case Shipped() => Update(orderId, tracking)` on the list method that returns the mapped items. Perturb only the imported mapper. A conditional `null` must fail even with `mapNotNull` or `nonNulls`.
- In Pur 0.7+, require the actual return with `@sequence recent = updates(events) -> return Timeline([...recent, ...older])`. Check both success branches with `@sequence try feed = await repo.load() -> emit(View(_ + feed.history))`. Test the real decoder, repository and BLoC together. Exercise boundary times and compare against an event just inside the window. An integer model can explain a missing boundary without proving the date library.
- For a product of two variable integers, use `--solver=z3` or `--solver=cvc5` with the matching executable on PATH. Version 0.3 also supports final `int` and `bool` primary-constructor fields inside a getter. Verify the origin of any assumed bounds. Solver selection does not change the structural checks for workflows.
- For optional work, use `/// @awaits api.save, cache.put`. Each matching call must appear and be directly awaited in this function, including in cleanup. This leaves ordering and path coverage open.
- For a method that should complete its write before notifying, use `/// @sequence await store.save -> notify`. The named direct calls must match in order and count on every normal exit. An early return is a path too. Separate checked steps into eager locals or statements. Avoid rewriting valid concurrency just to satisfy a sequence.
- In Pur 0.4+, bind the response with `/// @sequence saved = await api.save(draft)` followed by `/// -> await cache.put(saved)`. A label tracks an eager final local and direct final aliases. Other identifiers match by spelling. Parentheses check all arguments, with `_` for a deliberate omission. Try a stale value as a negative control.
- For a terminal try/catch, use `/// @sequence try data = await fetch() -> emit(Ready(data))`. It covers the try body alone. For a fully consumed `async*` stream specify every `yield` using a bound label, for example `/// @sequence data = await fetch() -> yield data`. Test cancellation and delayed writes separately.
- For a sealed result mapper, use `/// @ensures case Failure() => RetryView(reason)`. It checks a single unguarded arm of a directly returned switch. Use the actual field names, check each required variant and test how missing inputs and errors reach that mapper.
- For a direct `Bloc` subclass, put `/// @transformer Edit sequential` on the class to protect one `on<Edit>` registration in the constructor. The other policies are `restartable`, `droppable` and `concurrent`. Check that event handlers await their work separately. Use `/// @emits Loading -> Ready` and `/// @emits catch Loading -> Failed` on a handler with a terminal try/catch. List every normal sequence, including `none` for a silent return. Test payloads and actual scheduling.
- For a repository, use `/// @on TimeoutException from api.fetch -> return Failure`, `-> throw ServiceUnavailable` or `-> rethrow`. Use a single outer try, a directly awaited call and explicit typed handler exits. Respect the existing error model. Other failures may escape.

## Verify

Check the project's CI and `build.yaml` for the intended solver. Preserve that selection in CLI and lock checks. The default runs in Dart. `--solver=auto` chooses Z3, cvc5 or the default in that order. Report the actual backend and external query count from `--json`. Handle unknown, timeout and missing executables as failed checks. Keep application behavior unchanged during adoption.

Run `dart analyze`, `dart run pur --require-contracts <path>` and the relevant tests. For a counterexample, reproduce the inputs in a test and compare the actual specification with the implementation. Diagnose overflow at the intermediate operation. Avoid strengthening preconditions merely to hide a failure. Treat unsupported or inconclusive output as an open question.

Review `dart run pur --list` against the intended declarations. If the project tracks `pur.lock`, use `dart run pur --check-lock` with the project's CI paths. Regenerate with `--write-lock` only for intended contract changes and inspect the diff.

When practical, check a deliberately wrong version in an isolated copy or pass a modified string to `checkContracts`. Expect the relevant diagnostic and verify the original still passes. Preserve other edits. Report the clauses covered, assumptions, and unverified behavior. The checker uses source syntax, assumes ordinary Dart core types, and does not audit every caller or resolve all possible exceptions.
