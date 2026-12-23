# What a passing check means

## Source boundary

`checkContracts` parses one Dart file using the analyzer. It reads marked
documentation comment tokens on top-level functions, methods, getters and
classes. A line starts with `/// @contract` followed by a directive and its
arguments. Strings are ignored. Unknown directive names, misplaced markers
and syntax errors in a marked file are diagnostics. A misspelled marker or
a removed clause cannot be inferred. Review contract changes as you review
test changes. `--require-contracts` guards against an entirely empty scan.

The checker assumes well-typed Dart and ordinary, unshadowed core and library
names. It does not resolve types, imports, inheritance, aliases or overloaded
operators. Run static analysis separately. Each check covers its declaration
only. An override, wrapper, different event bucket or caller needs its own
contract or tests.

## Value rules

- Use explicit `int` and `bool` input and return types. Inputs include named
  parameters. Default values are irrelevant because all allowed input values
  are considered. `result` is reserved for postconditions.
- Multiple `requires` clauses are conjoined. They must leave at least one
  possible input. A declaration with `requires` must have an `ensures` clause.
  Every reachable return must satisfy every postcondition.
- Supported expressions include decimal integers, booleans, simple names,
  parentheses, unary `-` and `!`, `+`, `-`, multiplication by a constant,
  comparisons, `==`, `!=`, `&&`, `||` and `?:`. Use initialized eager final
  or const locals without shadowing. Branch with `if` and `else`.
- Getters on an enum or an extension on that enum in the same file can
  use `this`, `index`, named constants and `switch (this)` with simple
  unguarded cases. Each member is checked. The index follows declaration
  order. Test any mapping between wire values and enum members separately.
- The model assumes [Dart native integers](https://dart.dev/resources/language/number-representation).
  Each executable arithmetic operation must fit in a signed 64-bit integer.
  Contracts and the solver use `BigInt`. A JavaScript target needs separate
  precision checks and tests.

### How counterexamples work

For each path, the checker represents integers as linear combinations of
inputs plus constants. It splits comparisons into integer inequalities,
enumerates boolean and enum choices and checks for a path satisfying the
preconditions and the negation of a guarantee. It uses Fourier–Motzkin
elimination with integer rounding to find contradictions, then reconstructs
integer witnesses. A fractional projection that cannot be lifted to an integer
assignment yields `inconclusive`. Only a contradiction discards a path.

This is a deliberately incomplete solver. It limits input count to 32,
boolean parameters to eight, expression evaluations to 30,000 per declaration,
and the sum of rows and candidate elimination pairs to 1,024 per step.
If a limit is reached, extract a smaller rule. Unsupported reachable code
and inconclusive results cause a failing check. No external prover runs.

## Workflow rules

These checks compare names and control flow in the syntax tree. They assume
other calls return normally. They cannot verify arguments, data flow,
hidden side effects, runtime dispatch or behavior inside another function.

**`sequence`** projects each path onto the named calls, preserving repetition
and whether each call has a direct `await`. Every normal exit must match the
list exactly. An explicit throw may end a matching prefix. At least one
syntactically normal exit is required. Both branches of every `if` are
considered, even if a predicate is always false. The supported forms are
blocks, plain `if/else`, eager local initializers, expression statements,
return, throw and expression bodies. Use direct invocations such as
`await api.save()`. Monitored calls in callbacks, arguments, null-aware
calls, cascades or conditions are unsupported. Getters, tear-offs, aliases
and calls through a different receiver spelling cannot stand in for a
named step. Loops, generators, try statements and switches are outside this
check. An unlisted call can start concurrent work.

**`on Type from call -> action`** requires an async method with one outer
`try` and no `finally`. The try block must satisfy the sequence `await call`.
Name a typed catch before a catch-all. The checker inspects the first
exact type-name match. It does not analyze subtype precedence. Every explicit
handler path must end in the given `return Constructor(...)`,
`throw Constructor(...)` or `rethrow`. A named call may be a factory,
function or constructor. Type arguments and arguments are ignored. An
unrelated catch or a new exception from cleanup is outside the check.

**`transformer Event policy`** expects a direct subclass of `Bloc` with a
single block constructor, including a primary constructor body. It looks
for exactly one direct `on<Event>` for the named simple event type, and a
matching explicit transformer invocation from a directly imported
`bloc_concurrency` library. An import prefix is allowed. This is a registration
check. A local identifier shadowing the library function, other event types,
an inherited registration, detached work or cancellation of underlying I/O
can affect actual scheduling.

## Tooling

```dart
import 'package:code_contracts/code_contracts.dart';

void main() {
  final report = checkContracts(
    '/// @contract ensures result >= 0\nint identity(int x) => x;',
    path: 'identity.dart',
  );
  for (final issue in report.issues) {
    print(issue);
  }
}
```

The CLI recursively reads `.dart` files, skips hidden directories and
`build/`, and does not follow directory entries that are symbolic links.
The builder defaults to `lib/` and skips `.g.dart`, `.freezed.dart`,
`.config.dart`, `.graphql.dart`, `.gr.dart`, `.gen.dart`, `.mocks.dart`,
`.drift.dart`, `.module.dart` and `.types.temp.dart` suffixes. Use the CLI
to check files outside that scope. To change the builder scope, configure
the consuming project's `build.yaml`.

```yaml
targets:
  $default:
    builders:
      code_contracts:
        generate_for:
          - lib/domain/**.dart
          - lib/data/**.dart
```
