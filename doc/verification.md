# What a passing check means

## Source boundary

`checkContracts` parses the annotated Dart file using the analyzer. It reads marked
documentation comment tokens on top-level functions, methods, getters and
classes. A line starts with a directive such as `/// @ensures`. The original
`/// @contract ensures` spelling is equivalent. Strings and unrelated tags
are ignored. Misplaced directives, common singular typos such as `@ensure`,
unknown names after `@contract` and syntax errors in a marked file fail the
check. Other misspellings can look like unrelated tags. Inspect `--list`
when adding rules. Use `--check-lock` to protect existing ones.

The checker assumes well-typed Dart and ordinary, unshadowed core and library
names. For [list contracts](collections.md) and [call counts](induction.md#count-invocations)
it can read selected model, mapper and helper declarations from direct imports.
[Composition](composition.md) follows successive direct imports within the same
package. There is no general resolution of types,
inheritance, aliases or overloaded operators. Run static analysis separately. Unmarked callers, overrides and
other event registrations need their own contracts or tests.

## User-supplied loop invariants

A `// @invariant` or `// @decreases` on a `while` or counted `for` opts its
whole declaration into [loop verification](invariants.md). This mode checks
the body, the decrease on back edges and the declaration's own `@requires`
and `@ensures` within its expression subset. Read-only input lists must be
stable. A reported abstract state may be unreachable. Review the invariant
before treating it as a failing input.

## List updates

[In-place list contracts](list_state.md) opt a function into verification
against a single entry snapshot. `old(xs)` reads the original input.
`permutation(xs)` checks occurrence preservation on return and maintains
the change in multiplicities across loop iterations. `originalIndex(xs[i])`
tracks a copied occurrence independently of value equality. The verifier
assumes ordinary writable Dart lists and sufficient capacity. `insert` and
`removeAt` require growable lists. See `listProofs` in the report.

## Calls checked by contract

[Compositional verification](composition.md) applies to imported helpers,
loop and list state proofs and their supported clients. Use `--modular` to
select this model for same-file scalar calls too. After checking a callee
for all inputs satisfying its preconditions, Pur establishes each
precondition at the call site. A fresh result and any changed list are
constrained by the verified contract. The caller proof must hold for
every such outcome. Unsupported operations and circular dependencies
cannot supply assumptions. Look for `callProofs` in a successful report.

## Sorting

[Sorting contracts](sorting.md) use occurrence labels and induction over
passes for a restricted family of Dart loops. The separate SDK rule assumes
the underlying sort returns an ordered permutation. Use `sortProofs` in the
report to distinguish them. Comparator laws, callback termination and
ordinary non-interfering list operations are assumptions.

## Scalar value rules

- Use explicit `int`, `bool` or same-file enum input and return types.
  [Time comparisons](#time-windows) also accept `DateTime` and Jiffy inputs.
  Inputs include named
  parameters. Default values are irrelevant because all allowed input values
  are considered. `result` is reserved for postconditions.
- Multiple `requires` clauses are conjoined. They must leave at least one
  possible input. A declaration with `requires` must have an `ensures` clause.
  Every reachable return must satisfy every postcondition.
- Supported expressions include decimal integers, booleans, simple names,
  parentheses, unary `-` and `!`, `+`, `-`, multiplication by a constant,
  comparisons, `==`, `!=`, `&&`, `||` and `?:`. Use initialized eager final
  or const locals without shadowing. Branch with `if` and `else`. With an
  [external solver](solvers.md), both operands of `*` may vary.
- An instance getter can read its class's final `int` and `bool` fields
  declared by the primary constructor, either by name or as `this.field`.
  They are independent input values. This assumes ordinary stable field
  reads without overrides. Construction sites and constructor invariants
  are outside this model.
- On an enum or an extension on that enum, use `this`, `index`, named
  constants and switch expressions with unguarded members, `||` or `_`.
  Qualify constants when two enums share a member name. All combinations of
  finite inputs are considered, including the receiver. A property such as
  `result.rank` can read an unambiguous same-file enum getter that has a
  value contract and no preconditions.
- For a same-file `int` enum getter, `@unique` rejects equal results from
  different members. `@increasing` requires each value to exceed its
  predecessor in declaration order. Neither accepts arguments or permits
  `@requires`. Combine them with `@ensures` to enforce specific values.
- In the default scalar mode a verified top-level function can call
  another non-generic top-level
  function in the same file with at least one `@ensures`. Supply every
  argument explicitly. Before evaluating the helper body, Pur checks
  each precondition using the caller's current path. Failure produces
  `requires_failed` at the call site. The caller uses the actual return
  expressions. Each helper's own proof is checked independently. Recursive
  calls, dynamic dispatch and arbitrary calls within clauses are unsupported.
- The model assumes [Dart native integers](https://dart.dev/resources/language/number-representation).
  Each executable arithmetic operation must fit in a signed 64-bit integer.
  Contracts and the solver use `BigInt`. A JavaScript target needs separate
  precision checks and tests.

### How counterexamples work

For each path, the built-in checker represents integers as linear combinations of
inputs plus constants. It splits comparisons into integer inequalities,
enumerates boolean and enum choices and checks for a path satisfying the
preconditions and the negation of a guarantee. It uses Fourier–Motzkin
elimination with integer rounding to find contradictions, then reconstructs
integer witnesses. A fractional projection that cannot be lifted to an integer
assignment yields `inconclusive`. Only a contradiction discards a path.

All modes limit input count to 32,
combined boolean and enum choices to 1,024, active function bodies to 32,
and expression evaluations to 30,000 per declaration including calls.
The built-in solver limits the sum of rows and candidate elimination
pairs to 1,024 per step.
If a limit is reached, extract a smaller rule. Unsupported reachable code
and inconclusive results cause a failing check. The default uses no external
process. See [the SMT model](solvers.md) for the other backends.

For an integer accumulator, [prefix induction](induction.md) compares two
updates over the same list. For a callback or repository method, the
[invocation check](induction.md#count-invocations) follows counts through
branches, loops and one helper. In both cases an inconclusive result fails
the check. The [test generator](induction.md#generate-a-test) requires
concrete inputs and a public signature it knows how to call.

## Time windows

The [shift example](../example/intervals.dart) uses a shared endpoint for
two consecutive shifts. Choose who owns that instant before writing the rule.
For shifts that include their start and exclude their end, the rule is
`@ensures result == (start <= at && at < end)` on a boolean function.
If the end means the **last included instant**, use `at <= end` instead.

### Comparing instants

In the comment, `<`, `<=`, `>` and `>=` compare instants of the same type.
In Dart code use `DateTime.isBefore`, `isAfter`, `isAtSameMomentAs` or
`compareTo` compared with zero. Pur models the sign of `compareTo`. It
rejects raw `DateTime` equality because two representations of the same
instant can differ in their UTC flags. The model uses integer microseconds
within Dart's native range of 100 million days on either side of the Unix
epoch. Calendar and time zone operations are outside the scalar interpreter.
The same input and precondition rules as other scalar contracts apply.

For code importing `package:jiffy/jiffy.dart` directly without a prefix,
the checker models the following Jiffy comparisons under the default
microsecond semantics tested with Jiffy 6.4.5.

| Expression in Dart | Meaning |
| --- | --- |
| `t.isBetween(a, b)` | `a < t && t < b` |
| `t.isBefore(a)` or `t.isAfter(a)` | `t < a` or `t > a` |
| `t.isSameOrBefore(a)` or `t.isSameOrAfter(a)` | `t <= a` or `t >= a` |
| `t.isSame(a)` | Same instant |

Pur uses this model without calling Jiffy. An explicit `unit:` is
unsupported. Check the behavior of your dependency version when upgrading.

### Comparing the contents of a filtered list

```dart
class Booking(final DateTime at);

/// @ensures result == bookings.where((b) =>
///     first <= b.at && b.at < next)
List<Booking> booked(List<Booking> bookings, DateTime first, DateTime next) =>
    bookings.where((item) =>
        !item.at.isBefore(first) && item.at.isBefore(next)).toList();
```

Here `==` specifies the sequence of retained items, including duplicates
and order. The proof uses an arbitrary input item. A direct, pure `where`
followed by `toList` keeps the same sequence for all inputs exactly when
both predicates agree for every item. The checker looks for a disagreement
using the selected solver and tries to report a witness at a named edge of
a nonempty window. An issue points to the predicate. A single differing
item suffices to refute the rule.

- Use a `List<T>` parameter or final instance field, a direct `where`
  with one synchronous inline callback and a direct `toList()`, optionally
  with literal `growable: false` or `true`. Extra filters, reordering and
  other uses of the list are unsupported.
- Write two comparisons joined by `&&` in the comment. Use the same
  timestamp in both comparisons and two distinct endpoint names.
  The row can be a timestamp or have a final timestamp field. Direct local
  imports of row declarations work as for other list contracts. You can
  wrap the comment after `=>` or `&&`.
- A Jiffy projection such as `r.at.asJiffy` must occur in the rule and
  predicate. Pur recognizes a same-file extension getter on `DateTime`
  returning `Jiffy.parseFromMillisecondsSinceEpoch(millisecondsSinceEpoch)`
  or `Jiffy.parseFromDateTime(this)`, including dot shorthand. The proof
  is about the converted value. Millisecond conversion can discard precision.
- Use typed parameters, final fields, or named eager final local bounds
  initialized with a supported `DateTime` constructor or a chain on
  `Jiffy.now()` using `add`, `subtract`, `startOf` and `endOf`.
  Local names are visible in this filter rule. Each endpoint is an
  independent symbolic instant. The proof covers ordered, equal and reversed
  bounds, without assuming that a day lasts exactly 24 hours.

For example, if `first` is the beginning of a day and `last` is the last
instant of that day, this rule catches a strict `isBetween(first, last)`.

```dart
/// @ensures result == entries.where((e) =>
///     first <= e.at.asJiffy && e.at.asJiffy <= last)
```

The checker assumes ordinary library methods, immutable timestamp reads,
pure predicate evaluation and normal completion. An endpoint witness
describes values at the comparison. The checker cannot establish that the
calendar code produces the desired dates, that a particular timestamp
survives input conversion, or that two reads of the clock are consistent.
Test those separately, including clock changes and short or long local days.

## Workflow rules

These checks compare names, selected arguments and control flow in the
syntax tree. They assume other calls return normally. They cannot verify
hidden side effects, runtime dispatch or behavior inside another function.
They run in Dart even when an external arithmetic solver is enabled.

**`@awaits api.save, cache.put`** checks every matching invocation, including
conditional calls, catches and cleanup. Each name must appear at least once.
Each matching site must use a direct `await` in this function. Returning the
future, passing it into `Future.wait` and awaiting inside a callback do not
satisfy this rule. No path coverage or ordering is implied. Unreachable
sites are still checked.

**`@awaits lock.synchronized -> db.put`** checks a callback explicitly.
Supply two different names. Each outer call must be directly awaited
in the annotated body or directly returned by a function declared to
return `Future`. Pass a single inline `() async` callback. Each such callback
must include a direct await of `db.put`. Every matching inner call must
belong to one of these callbacks. Further nesting fails. Conditional
calls are still allowed. The arrow asserts that the named wrapper waits
for the callback's future. Verify this assumption against the wrapper.

**[`@sequence expanded`](composition.md#checking-a-workflow-across-files)**
compares the expected calls with the checked local sequences of cooperating
`Future<T>` procedures. Each link must be directly awaited. An interface
needs an explicit `@sequence from` binding. Inspect `sequenceProofs` for the
assumed implementation and the call sites. Run a test with the actual
dependency injection setup and delayed futures to check scheduling.

**`@sequence`** projects each path onto the named calls, preserving repetition
and whether each call has a direct `await`. Every normal exit must match the
list exactly. An explicit throw may end a matching prefix. At least one
syntactically normal exit is required. Both branches of every `if` are
considered, even if a predicate is always false. The supported forms are
blocks, plain `if/else`, eager local initializers, expression statements,
return, throw and expression bodies. Use direct invocations such as
`await api.save()`. Monitored calls in callbacks, arguments, null-aware
calls, cascades or conditions are unsupported. Getters, tear-offs, aliases
and calls through a different receiver spelling cannot stand in for a
named step. An unlisted call can start concurrent work. Loops, switches
and nested try statements are outside this check. There are two explicit
scopes for try blocks and generators below.

### Following a value through a sequence

```dart
/// @sequence item = await api.lookup(id: event.id)
/// -> await cache.set(present: item != null)
/// -> emit(Ready(item, timestamp: _))
```

- Each `/// ->` immediately after a sequence continues the same rule.
  You can also wrap a call or list after `(`, `[` or a comma with another
  `///` line.
  The lock records the joined text, including arguments.
- `item =` binds the result of that call to its eager `final` local on each
  path. The label is local to this rule and must occur later as a value.
  Pur resolves references to that declaration through enclosing blocks and
  simple immutable aliases. A new variable with the same spelling fails.
  Keep the number of distinct positions and bindings at a join within 256.
- An unbound identifier such as `event` is checked by spelling. Reassignment,
  parameter shadowing, changing getters and mutations of the object are
  outside the model. A label in a method name or named argument key never
  binds a value.
- A bare step such as `emit` ignores its arguments. Parentheses require
  the exact positional count, positional order and set of named keys.
  Named argument order is irrelevant. `_` accepts any one expression.
  Patterns can include property reads, simple literals, `==`, `!=`, `+` and
  nested calls, including a shorthand factory such as `emit(.ready(data))`.
  Their structure must match, even if a different expression
  computes the same value. Type arguments and `const` on actual calls do
  not establish a type guarantee.
- End with `return View(items)` or `return await load(id)` to require that
  exact call as a return expression on every normal exit. An expression
  body counts. Storing the call and returning a local fails this form.
  Alternatively, end with `return item` to require the earlier bound value,
  as in `item = await fetch(id) -> await cache.put(id, item) -> return item`.
  Only a bound label or a call with parentheses may follow `return`.
  A return step cannot be captured or combined with `yield`.
- A predicate argument such as `write((rows) => rows.contains(item))`
  requires the actual list literal to include `item` unconditionally.
  Use the method parameter directly or reference a bound sequence label.
  The literal may be inline or assigned to a single eager final local in
  the preceding statement and passed once. Spreads, collection conditions
  and loops can contribute other elements. They cannot establish membership.
  A `map(...).toList()` may be empty when its input is empty. Pur requires
  explicit evidence even when callers normally supply a nonempty list.
  This check does not evaluate `==`, prove uniqueness, ensure that other
  entries survive, or track mutations of objects.
- To check a list, write `View([...newItems, ...oldItems])`. Only nonempty
  lists consisting entirely of unconditional spreads are supported in the
  pattern. The order and number have to match. For `emit(View(_ + feed.history))`
  only the right operand is constrained. This checks syntax, without
  inspecting the implementation of `+` or the contents of either list.
- A step can monitor one call on another call such as
  `batch.map(decode).toList()`. The receiver `batch.map(decode)` is matched
  by its normalized source spelling, including `decode`. Use labels and
  wildcards in arguments of the outer call only.
- `@sequence try ...` starts at the body of the final top-level `try` with
  catches and no `finally`. Simple setup, an optional loading block with
  eager locals and calls, or a guard such as `if (busy) return;` may precede it.
  Setup, paths that skip the block and catch
  handlers are outside this rule. Use `@emits catch`, `@awaits` or a typed
  `@on` policy where appropriate.
- For an `async*` method include a `yield label` step for each emission.
  Every yield must use the bound value. The model assumes full consumption
  and normal completion. It excludes `yield*`, `sync*`, cancellation, stream
  errors and a combination with `@sequence try`. A direct await only shows
  that the returned future was awaited. A repository can still start
  detached work internally.

### Storage key agreement

Put `/// @ensures sameKey(load, save)` above the class. Name two different
methods or getters defined there, in either order. Pur looks for one read
in one member and one write in the other. Both must reference the same
final store field, or each must obtain preferences through an eager
`final prefs = await SharedPreferences.getInstance()`. The latter is a
syntactic convention and requires no Flutter dependency in Pur.

- Use `get/put`, `read/write` or a matching `getX/setX` pair with `X` equal
  to `String`, `StringList`, `Bool`, `Int` or `Double`. The arguments are
  positional, key first and value second for a write. Use one direct
  access per member. A single returned or awaited `synchronized` call
  enclosing a zero-argument async callback is also supported.
- Keys may be string literals, class `static const` strings, typed
  parameters, or eager final local aliases. In a string interpolation
  use a typed parameter or one property of it. Match parameter names,
  declared types, property names and literal text in order. Other
  expressions, ambiguous accesses and mutable bindings are unsupported.
- The comparison assumes the caller supplies the same scope values and
  interpolated properties have stable string representations. It checks
  the two access sites. It cannot prove the access always runs, different
  accounts have distinct keys, serialization round-trips, the backend
  accepts the write, or the reader returns the stored value. Test these
  separately. Use `@awaits` or `@sequence` for completion and order.

### Mapping a type to a value

`@ensures case Failure() => RetryView(reason)` is a structural check. Use a
synchronous function returning a single switch expression. The rule selects
one explicit, unguarded `Failure(...)` arm by name. Bind fields under their
own names, such as `Failure(:final reason)`. Each ordinary value identifier
in the output pattern must be bound by the arm. The same argument matching
rules apply, including `_`. Every branch of a conditional result must match
the requested call. A missing arm, `null` alternative or substituted field
fails. Other variants need their own clauses.

For a string literal or an enum-style member, the result must match on
every alternative of that arm. Pur compares literal values and accepts
either `.web` or `Channel.web` for an explicit `Channel` or `Channel?`
return type. It compares member names structurally. It does not evaluate
getters, look up aliases or infer that two different names have the same
value. Use unshadowed type names and check types with the Dart analyzer.

For these two output forms, a method can also begin with
`if (value is Type) return literal;` or directly return
`value is Type ? literal : fallback`. The test must be positive, on the
sole parameter, and use the exact type in the clause. The then branch
must return directly. A different guard fails even when the same literal
appears somewhere else. This leaves the fallback unconstrained.

On [grouped totals](collections.md#check-the-category-as-well-as-the-amount)
a case describes the named enum field of a summary for one selected variant.
This additional check requires a verified partition on the same method.

This checks the shape of the selected arm. It cannot establish that the arm
is reachable, that cases are disjoint, or that a factory preserves its
arguments. Use the analyzer to check exhaustiveness and types. Use tests to
check the constructed value and any upstream filtering. A case clause
cannot substitute for a numeric postcondition in a verified helper.

### Following a variant through a list

The [parcel example](../example/delivery.dart) uses three independent
contracts. Each checks a different declaration.

1. A decoder directly returns `response.when(...)` or `response.maybeWhen(...)`
   on its only parameter. The name in `@ensures case shipped() => Shipped(id)`
   selects the named callback `shipped`. Its one positional parameter can
   have any name. The expected `id` matches a read from that parameter.
   The callback must return a single expression synchronously. The dispatch
   implementation and `orElse` are outside the check.
2. A synchronous `List<Output>` function takes a `List<Input>` first. The
   case name now selects an input type. For example, `@ensures case Shipped()
   => Update(id)` requires one returned mapping for `Shipped`. Use the root
   type or a variant of a simple sealed class hierarchy in a single library
   file. The mapper must switch on that item, either inline, in a top-level
   function, or in a method switching on `this`. An earlier pattern that
   might intercept the case is unsupported. A missing arm, a branch that
   can return `null` or a different argument fails the check.
3. Use a separate `@sequence` to connect the decoder call, list call and
   returned view. Another rule can check the value passed to `emit`.

The list may use `map`, `map(...).nonNulls.toList()` or `mapNotNull`,
optionally after `whereType<T>()`. Pur also follows a typed collection
extension returning that filter and mapping, optionally via a private
generic helper that receives the mapper. Use eager final locals and a
single return. Combine groups using unconditional spreads or
`[a, b].expand((g) => g).toList()`. The selected case must reach the
returned collection through one branch. Filtering it again, leaving the
group out or including it twice fails. A disjoint group can have its own
transformations. Add a clause for each variant that needs protection.

The CLI and builder read direct, unprefixed local imports under `lib/`
without `show`, `hide` or conditional imports. With `checkContracts`, pass
`imports: {'models.dart': modelSource}` using the exact import URI. Use
unambiguous declarations and the usual meanings of the collection methods.
Pur assumes stable fields, no side effects on the data, no overriding of
the selected mapper and normal completion. It does not resolve dynamic
dispatch, prove library implementations or inspect arbitrary predicates
such as time filters. Test the entire path with actual payloads as well.

### Error and event policies

**[`@success Saved from api.save when reply.accepted`](success.md)** checks
the necessary response conditions for a direct emit or return. A named
`via Extension.getter` selects a checked validation body. See `successProofs`
for the source, route, guards and publication. See `issues[].reply` for a
symbolic response that can slip through the checks.

**[`@on call -> action`](failures.md)** checks a conditional failure path.
Name a unique awaited leaf in the checked local or expanded sequence.
Each intervening call must await the next and preserve the error. A
terminal untyped catch can emit, return, throw, rethrow or perform
explicit calls using `error` and `stack` for the two catch parameters.
Inspect `failureProofs` for the source, bypassed calls and handler.
The checker assumes failure of the named call and normal completion of
earlier actions. It makes no prediction about how often either happens.

**`@on Type from call -> action`** requires an async method with one outer
`try` and no `finally`. The try block must satisfy the sequence `await call`.
It also accepts a single eager argument such as `return Success(await api.fetch())`.
Name a typed catch before a catch-all. The checker inspects the first
exact type-name match. It does not analyze subtype precedence. Every explicit
handler path must end in the given `return Constructor(...)`,
`throw Constructor(...)` or `rethrow`. A named call may be a factory,
function or constructor. Match the spelling, including a shorthand factory
such as `return .failure`. Type arguments and payloads are ignored. An
unrelated catch or a new exception from cleanup is outside the check.

**`@emits Loading -> Ready`** collects the distinct sequences of direct
`emit(State(...))` calls at normal exits. Use `|` for alternatives and `none`
for the empty sequence. Both missing and extra alternatives fail. Both arms of
an `if` count, even if a condition is constant. Return ends a path. An
explicit throw or rethrow does not count as a normal exit.

The supported error form is a single terminal `try` with one or more catches
and no `finally`. Also declare `@emits catch Loading -> Failed` for the union
of normal exits from those handlers. Each catch starts with the sequence from
before the `try`. Inside the try block only the last statement can emit, as
a direct call. Nested emissions and passing `emit` to another function are
unsupported. Keep the combined set of active paths and exits within 256.
The checker does not determine which errors actually occur, whether an
emission throws or whether a state reaches a listener.

**`@transformer Event policy`** expects a direct subclass of `Bloc` with a
single block constructor, including a primary constructor body. It looks
for exactly one direct `on<Event>` for the named simple event type, and a
matching explicit transformer invocation from a directly imported
`bloc_concurrency` library. An import prefix is allowed. This is a registration
check. A local identifier shadowing the library function, other event types,
an inherited registration, detached work or cancellation of underlying I/O
can affect actual scheduling.

### Latest request wins

Put `/// @ensures latest(Search)` or `/// @ensures latest(Track, Poll)`
on the class. Name the exact types in the `on<T>` calls. List together
the registrations that compete for a single result. Use a separate rule
for an independent result. Pur does not infer a key from event payloads.

The checker looks for a particular race. A suspends, B starts a newer
request in the same scope, then A resumes and can still emit. Pur reports
`stale_emit` at each unprotected call, including calls inside `catch`.
It also reports `cancelled_request` for a normal path that invalidates
pending work and exits before its first await or emission. This catches
an immediate guard return even when `@transformer` passes. A deliberate
cancel-only event needs a different contract.

The check uses a bounded set of states at each statement. A handler starts
idle. An immediate emission records activity. At an await a current request
can resume either current or stale. A stale request stays stale. A guard
splits these possibilities and a branch join takes their union. An unrelated
condition can go either way. Catches include possible failures on both
sides of a suspension. This analysis runs in Dart with every solver setting.

- A single `restartable()` registration suppresses cancelled emissions
  through the framework emitter. Each `on<T>` has its own subscription.
  Use the standard concurrent default, explicit `concurrent()` or
  `restartable()` from a direct `bloc_concurrency` import. For queueing or
  dropping events use `@transformer`. Global overrides are outside the model.
- With concurrency or several registrations, use one private instance field
  such as `int _revision = 0;`. Each handler captures
  `final id = ++_revision;` once in the outer block. A guard may skip work
  before that point. Compare the final local and field directly with `==`
  or `!=` in an `if`. After another await, check again. Keep both names
  dedicated to this operation. Pur rejects other uses of the field in the
  class. The model assumes no external writes, reentrant dispatch, counter
  overflow or loss of integer precision.
- Use a direct constructor registration as for `@transformer`. Pass an
  inline callback or a method tear-off. One returned or directly awaited
  call to a same-class method is supported, including a returned switch
  expression whose arms forward the emitter as the last positional argument.
  Use direct emitter calls, local variables, direct awaits, ordinary
  `if` statements, returns and `try/catch`. Each handler must have an emission
  after a suspension. Nested callbacks, emitter aliases, loops and `finally`
  fall outside this subset.

The property applies to direct emitter calls. A syntactically possible
path can be unreachable at runtime. The check assumes ordinary Bloc and
Dart name resolution and evaluates no arbitrary helper bodies. It cannot
guarantee progress, cancel side effects, determine equality of states, or
verify that the repository data is fresh. Test request order with controlled
futures. Include a late success, a late failure and a skipped refresh.
An independent `@sequence` still requires all of its steps on every normal
exit, including a new early return. An `@emits` rule should include `none`
only when a silent path belongs in the intended behavior.

## Tooling

Run `dart run pur --list` to see the discovered contracts. `--write-lock`
writes `pur.lock` in the working directory after a nonempty passing scan.
`--check-lock` compares the same scope with the saved file, including
relative paths, declaration names, directive text and duplicate counts.
Line numbers and source order are ignored. Review the diff for intended
edits, renames and removals. The builder checks files individually. Lock
verification runs only from the CLI.

```dart
import 'package:pur/pur.dart';

void main() {
  final report = checkContracts(
    '/// @ensures result >= 0\nint identity(int x) => x;',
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
      pur:
        generate_for:
          - lib/domain/**.dart
          - lib/data/**.dart
```
