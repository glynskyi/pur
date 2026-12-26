# Write the result beside the function

A list of imported IDs should skip malformed rows and keep the order of
successful parses. The loop can use any local variable names. Describe
the expected output separately in a documentation comment.

```dart
extension ParseRows on Iterable<String> {
  /// @law `result == [for (final row in this) ?parse(row)]`
  List<int> parsed(int? Function(String) parse) {
    final ids = <int>[];
    for (final line in this) {
      final id = parse(line);
      if (id != null) ids.add(id);
    }
    return ids;
  }
}
```

From the repository root, run
`dart run pur --list --require-contracts example/laws.dart`.
Remove the `?` in the law and run it again. The new specification would
also emit a null for a malformed row. Pur reports `law_unproved` and shows
the different equations. No runtime input or external solver is needed.

## Built-in equations

Use one `/// @law` per declaration. For a list or map, write
`result ==` followed by a comprehension with one `for`. You can wrap
after an opening bracket, a comma or `&&` and continue with `///`.
Backticks around the expression are optional. They keep Dartdoc from
turning square brackets into links and leave the contract lock unchanged.
See [both examples](../example/laws.dart).

The [collection translator](../lib/translation.dart) binds each side in
the original parameter scope. Instance extensions can use `this` and
`entries`. In the example the initial output is empty. The next step
appends the transformed item only if it is non-null. Equality of the
starting state and transition for an arbitrary item implies equality of
the result by induction on the finite input. A spread concatenates in
order. A map write replaces the value for a repeated key.

The checker compares normalized terms. Equivalent expressions outside the
supported forms can be rejected. It assumes well-typed Dart, stable finite
inputs, conventional SDK collections and total deterministic callbacks.
It checks the output on normal returns. Effects, exceptions, callback counts
and absence of overflow need separate reasoning. Run `dart analyze` and
keep the runtime tests. [Loop invariants](invariants.md) and
[sorting contracts](sorting.md) have their own checkers.

## Project proofs

Some contracts need domain knowledge. For instance, a stable sort of
records must preserve ties, and caching keys must work for singletons.
A project can define a small language in Dart expression syntax.

```text
/// @law stableSortOf(result, this, byKey(selector, descending: false)) &&
///   calls(selector) == length
```

The stock CLI and builder report `missing_law_model` for this example.
The project runner must prove it. Pur never executes code from comments,
downloads plugins or treats `pur.lock` as evidence.

1. Parse the source with the analyzer and obtain the exact annotated
   declaration. Match the complete conclusion with `LawBinding.bind`.
   Use finite sets of token choices or dotted names for parameters.
   The following call binds the
   direction and count without reading the implementation.

   ```dart
   final goal = LawBinding.bind(
     declaration,
     'stableSortOf(result, this, byKey(selector, descending: direction)) && '
     'calls(selector) == count',
     parameters: {
       'direction': {'true', 'false'},
       'count': {'length', '0', '1'},
     },
   );
   ```

2. Use `goal.values` for the specification side of the theorem. Derive
   the actual order and callback count independently from the body.
   Reject unsupported effects and unproved callees. Prove the obligations
   for every supported input. Matching a pattern does **not** prove it.
   For list and map laws, `LawBinding.collection` and `collectionGoal`
   expose the independent target equation. Pur still checks these itself.
3. When a project proves a loop, pass `loops: [LoopLaw(loop,
   invariants: [...], decreases: ...)]` to `bind`. Use the actual analyzer
   `WhileStatement` or `ForStatement`. Each invariant and the decreasing
   measure must match the comments attached to that loop. The model must
   prove entry, preservation, exit and termination. Omitting `loops`
   keeps ordinary loop checking enabled.
4. Only after successful verification, provide the bindings via the
   `proveLaw` callback of `checkContracts`, `PurVerifier.check` or
   `runPur` in `package:pur/cli.dart`. Look up by normalized path and
   qualified name. Reject changed source or dependencies. The CLI passes
   paths relative to its working directory. Pur checks the bound scope,
   declaration tokens, clause and loop locations again. It checks other
   directives such as `@ensures` separately.

The callback and domain model form part of the trusted code. Audit both
and test them by changing just a law and just its implementation. Check the
[working KTX runner](https://github.com/glynskyi/ktx/tree/master/verification)
for an example that verifies the checkout before checking its lock.
