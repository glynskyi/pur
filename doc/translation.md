# From a Dart loop to an equation

A report converts zero-based offsets into human-readable pages. An empty
input gives no pages. Repeated valid offsets give repeated page numbers.
An offset equal to the page count is already past the end.

```dart
/// @ensures result == [for (final x in offsets) if (0 <= x && x < count) x + 1]
List<int> pageNumbers(List<int> offsets, int count) {
  final pages = <int>[];
  for (final offset in offsets) {
    final valid = offset < count && offset >= 0;
    if (valid) pages.add(1 + offset);
  }
  return pages;
}
```

From a Pur checkout, inspect the [function](../example/collections.dart)
and then check the contracts in the file.

```sh
dart run pur --translate=pageNumbers example/collections.dart
dart run pur --require-contracts example/collections.dart
dart run pur --solver=z3 example/collections.dart
```

The last command needs Z3. The built-in solver handles this example too.
The same contracts work with `build_runner`. To inspect an extension method,
supply its qualified name, for example `--translate=MyExtension.method`.

## Reading the result

The first command reads the declaration even if it has no comments.
It prints JSON in `translation` mode and never runs a solver or changes a
lock file. The parameters `offsets` and `count` get the symbols `p0` and `p1`.
Renaming the loop variable does not change the equation.

| Field | Formula for this loop |
| --- | --- |
| `source` | `p0` |
| `initial` | `[]` |
| `guard` | `((element < p1) && (element >= 0))` |
| `value` | `(1 + element)` |
| `next` | `(((element < p1) && (element >= 0)) ? append(out, (1 + element)) : out)` |

`out` is the output accumulated before the current item. `evaluate` lists
eager locals in order, including those whose values are discarded. The
translator inlines these bindings into later terms. The other update
operations are `concat` for a spread and `put` for a map entry.

## What the proof checks

The author supplies the expected result in `@ensures`. Pur independently
translates the implementation and the contract. In a list contract `==`
means element-wise equality in order. Dart's normal list equality still
applies outside the contract.

Take an arbitrary item `x` at an arbitrary valid position. Let `g` and `v` be
the implementation guard and value, and `h` and `w` the expected ones. Pur
searches for these failures using the selected arithmetic solver.

1. An evaluated operation in the implementation can overflow a signed
   native 64-bit integer, even if it is in an unused local.
2. `g ≠ h`, so one side skips the item and the other keeps it.
3. `g ∧ h ∧ v ≠ w`, so both append but the new values differ.

Both outputs start empty. If the prefixes agree before a step, equal
decisions and equal appended values keep them equal afterwards. Induction
gives equal results for any finite input length, including zero. This also
accounts for order and multiplicity. For the increment above, `offset < count`
ensures that adding one fits even at the largest allowed count.

Try changing `offset >= 0` to `offset > 0`. A witness is `offsets = [0]` and
`count = 1`. The contract asks for `[1]` and the implementation returns `[]`.
Moving `1 + offset` into a local before the guard is a different bug.
The largest native integer overflows before it can be filtered out.

## Supported code for integer list proofs

- Return a fresh `List<int>`. Use one `List<int>` input with optional
  additional `int` and `bool` parameters. The comprehension needs one
  `for (final x in xs)` or `for (final (i, x) in xs.indexed)`. Indexed
  positions start at zero. Use fresh local names and inferred bindings.
- Use boolean operations, comparisons, conditionals, integer literals,
  addition, subtraction and multiplication. Products of two variable
  quantities need [an external solver](solvers.md). Arithmetic in the
  contract uses mathematical integers.
- Write the body as a list comprehension, a single for-in loop with
  leading `final` locals and a guarded `add` to a fresh empty list, or
  `xs.where(...).map(...).toList()` with either stage optional. Pipeline
  callbacks must be synchronous arrow functions with a single inferred
  parameter. A literal `growable` flag is allowed.
- These proofs cover all input values. Put bounds in the guard. Use the
  [grouped total rules](collections.md) for bucket preconditions and sums.
  A second append, a stateful filter, an unmodelled call or another loop
  is unsupported. Unsupported or inconclusive checks fail verification.

## Using the translator from a Dart tool

Use the analyzer to select a function or method body. Add `analyzer` and
`pur` as development dependencies for a script like this.

```dart
import 'dart:convert';
import 'dart:io';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:pur/translation.dart';

void main() {
  final text = File('example/collections.dart').readAsStringSync();
  final unit = parseString(content: text).unit;
  final function = unit.declarations.whereType<FunctionDeclaration>()
      .singleWhere((d) => d.name.lexeme == 'pageNumbers');
  final equation = translateCollection(function.functionExpression.body);
  print(jsonEncode(equation.toJson()));
}
```

The translation API also supports pairs, `MapEntry` patterns, map literals,
typed positional callbacks, a returned list destination, spreads, null-aware
elements and `if (value case final x?)`. A nullable map operation on a
receiver can produce this recurrence.

```text
initial = []
next = ((fn0(element) != nil) ? append(out, fn0(element)) : out)
```

`fn0` denotes a total deterministic function supplied as parameter zero.
`isFnN` denotes a predicate. Repeated terms denote the same mathematical
value. These equations do not count calls. The
[KTX study](https://github.com/glynskyi/pur/tree/main/tool/ktx) supplies
separate specifications and induction rules for these richer outputs.
The built-in list contract above only checks integer projections.

## Trust boundary

Run `dart analyze` as well. Translation uses the syntax tree and lexical
bindings. It assumes well-typed code, finite stable inputs, normal SDK
collection semantics, successful allocation and no mutation through aliases.
The receiver or destination must support its intended operations. Callback
purity and termination are assumptions. Exception behavior, object identity,
VM scheduling and custom overrides are outside the model.

For application-specific models only, `pureGetters` and `pureCalls` let a
caller explicitly trust named projections, functions or constructors.
Use a leading dot for an instance method such as `.toDouble`. The translator
preserves the arguments and treats these symbols as uninterpreted functions.
It does not prove a constructor's behavior or floating-point accuracy.
The CLI supplies neither allowlist. On an unsupported node the API throws
`UnsupportedTranslation` with the source offset. A translation alone
provides no correctness verdict. The translator and the choice of the
contract remain part of the trusted reasoning.
