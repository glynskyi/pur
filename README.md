# pur

Catch a late search response that overwrites fresh data, a stale cache write
or a missing group in a report. Write a rule next to a Dart declaration and check it from the CLI or
`build_runner`. Your app needs no imports, generated Dart files or runtime checks.

The value checker uses symbolic execution to search for an input that breaks a
rule. Workflow checks follow Dart calls and can prove predicates on their
replies. Both produce file and line diagnostics that can fail CI.

For list and map transformations, write the expected output next to the
function. With [`@law`](doc/laws.md), Pur compares the input, initial
collection and effect of each iteration with the implementation. A project
can also connect its own proof rules to the same comments and contract lock.

```dart
/// @law `result == {for (final (id, name) in users) id: name}`
Map<int, String> byId(List<(int, String)> users) => {
  for (final (index, label) in users) index: label,
};
```

An API can complete normally with `accepted: false`. Use
[`@success Saved from api.save when reply.accepted`](doc/success.md)
to check that the BLoC or Result adapter requires an affirmative reply.
Pur can show the response fields that still allow a false success.

A use case that catches an exception and returns an empty list can turn
a failed request into an empty success screen. [Trace the failure](doc/failures.md)
from its source through a repository and a use case to a BLoC or a Result
adapter. Check that the original error reaches the intended handler.

With [compositional verification](doc/composition.md), Pur checks the
preconditions at a call and uses the helper's verified postconditions
afterwards. A [queue example](example/checked_calls.dart) proves that a
failed search can never pass `-1` to a list edit.

A repository can pass its own tests and still send the wrong order for a
BLoC event. [Follow the request across files](doc/composition.md#checking-a-workflow-across-files)
to check which order reaches the API, which reply reaches the cache and
where each layer waits. The [example](example/order_flow/lib/order_bloc.dart)
uses a plain Dart callback so you can try it without Flutter.

For [in-place list changes](doc/list_state.md), check that a drag preserves
every card with `/// @ensures permutation(cards)`. Describe its destination
with `originalIndex(cards[to]) == from`, even when two cards compare equal.
Use `old(cards)` to read the input before any writes.

For [loops you write](doc/invariants.md), put `// @invariant` above a
`for` or `while`. Pur checks the initial state, each iteration, termination,
index safety and the result on every exit. For example, prove that a search
returns the **first** matching reading even when several exceed a limit.

For [custom sorting functions](doc/sorting.md), Pur infers loop invariants
from Dart source. Check that the sort finishes, keeps every occurrence and
preserves the input order of ties with `/// @ensures sorted(items, stable: true)`.

Pur can also [turn a counterexample into a test](#save-a-failing-test).
In KTX 2.2.0 a one-item sort skipped the selector. Pur found the input
`[42]`, generated a failing Dart test and verified the corrected call count
in 2.2.1 using the same contract. A separate [Dafny proof of KTX sorting](https://github.com/glynskyi/pur/tree/main/tool/ktx/sort)
checks termination, preservation of every occurrence, order and stability
under a consistent comparator. It runs in this repository's CI.

The default checker runs entirely in Dart. For calculations such as
`units * unitPrice`, [choose Z3 or cvc5](#products-and-smt-solvers).

## Try a coupon rule

A coupon can bring an invoice down to zero. It should never turn the invoice
into credit. Put this in `lib/billing.dart`, with amounts in cents.

```dart
/// @requires subtotal >= 0 && coupon >= 0
/// @ensures result >= 0 && result <= subtotal
/// @ensures coupon >= subtotal || result == subtotal - coupon
/// @ensures coupon < subtotal || result == 0
int amountDue(int subtotal, int coupon) {
  if (coupon >= subtotal) return 0;
  return subtotal - coupon;
}
```

Use Dart 3.14 or later. In a Flutter app, use `flutter pub add dev:pur`
for installation.

```sh
dart pub add dev:pur
dart run pur --require-contracts lib/billing.dart
```

Try removing the `if`. The next check exits with code 1 and gives you a
reproducible case.

```text
lib/billing.dart:2:1 [ensures_failed] amountDue: result >= 0 && result <= subtotal fails for subtotal=0, coupon=1, result=-1.
```

Restore the guard and the check passes. The last two clauses also catch an
implementation that always returns zero.

**`@requires` describes what must hold on entry.** Pur checks `@ensures` on
every reachable return under those assumptions. It also checks calls between
verified functions, including [imported helpers](doc/composition.md#imported-functions).
Validate external inputs and test other callers separately.

## Choose a contract

Put declaration rules on separate `/// @` lines above annotations such
as `@override`. Inside a function, place loop rules immediately above
the loop on separate `// @` lines.

| Risk | Contract | What gets checked |
| --- | --- | --- |
| A debit spends too much | `@requires amount <= credit` | The assumption at each supported call in another verified function |
| Reordering loses a card or duplicates another | [`@ensures permutation(cards)`](doc/list_state.md) | Every input occurrence survives exactly once |
| A search misses an earlier match | [`@invariant forall(0, i, (k) => samples[k] <= limit)`](doc/invariants.md) | Every item in the processed prefix, including paths through `continue` |
| Equal-priority jobs change places | [`@ensures sorted(jobs, by: priority, stable: true)`](#will-tied-jobs-keep-their-place) | Order, preservation of every item and stability |
| A loop counts invoices due today as overdue | `@ensures result == days.where((x) => x > 0).length` | Initial count and update for every prefix |
| A callback skips a singleton | `@ensures calls(selector) == length` | Total invocations for each possible input length |
| A submit handler saves twice | `@ensures calls(repository.save) == 1` | Direct invocations on normal returns |
| Stock goes negative | `@ensures result >= 0` | Every reachable return for allowed inputs |
| An event disappears at midnight | `@ensures result == events.where((e) => start <= e.at && e.at < end)` | Exact membership, including both boundaries |
| The chart drops empty slots | `@ensures result.length == 8` | Number of output items |
| The chart is shifted by one | `@ensures result[i].slot == i + 1` | The label of each item in a counted loop |
| A report loses bookings | `@ensures result.sum(occupied) == input.sum(seats)` | Each input contributes its seat count once |
| Revenue goes to the wrong channel | `@ensures case Online() => Revenue(channel: .web)` | The enum group selected for an input and the field stored in the output |
| A nullable mapper drops a parcel | `@ensures case Shipped() => Update(orderId, tracking)` | One returned mapping for that variant, including the fields passed to the constructor |
| Two enum members share a wire code | `@unique` | Distinct integers across the entire enum |
| A higher setting lowers the output | `@increasing` | Strictly increasing integer getter in declaration order |
| A use case swaps two IDs | [`@sequence expanded`](doc/composition.md#checking-a-workflow-across-files) | Argument forwarding, order and awaits through checked calls |
| A write completes too late | `@sequence await api.save -> await cache.put -> notify` | Order, count and explicit awaits on normal paths |
| The cache receives a draft | `@sequence saved = await api.save -> await cache.put(saved)` | The write uses the response from this call |
| A successful save disappears on the next read | [`@ensures sameKey(saved, replace)`](#can-the-next-screen-read-the-write) | Store, accessor pair and key including the account scope |
| A lock finishes before the underlying write | `@awaits lock.synchronized -> box.put` | Both the outer future and the inner await |
| An error disappears in a mapper | `@ensures case Failure() => RetryView(reason)` | The switch arm forwards the failure reason |
| A branch drops an await | `@awaits api.save, cache.put` | Every matching direct call site, including cleanup |
| A use case swallows a failed read | [`@on api.fetch -> emit(Failed(error))`](doc/failures.md) | Direct awaits, propagation and the original error argument |
| A declined write shows “Saved” | [`@success Saved from api.save when reply.accepted`](doc/success.md) | A guard on the actual awaited reply before success |
| A timeout becomes an empty success | `@on TimeoutException from api.fetch -> return Failure` | Protected await and explicit exits of the typed handler |
| Edits start running concurrently | `@transformer Edit sequential` | One direct `on<Edit>` registration with the named transformer |
| An old request replaces a newer result | [`@ensures latest(Track, Poll)`](#which-request-wins) | Check direct BLoC emissions after each await, including errors and fallbacks |
| A failed refresh shows stale data | `@emits catch Loading -> Failed` | Named states emitted by the catch path, paired with a normal path rule |

### Did the right card move?

For a drop at a final index, the new list must contain exactly the same
occurrences. Checking the destination also catches removing the wrong item.

```dart
/// @requires 0 <= from && from < cards.length
/// @requires 0 <= to && to < cards.length
/// @ensures permutation(cards)
/// @ensures originalIndex(cards[to]) == from
void move<T>(List<T> cards, int from, int to) {
  cards.insert(to, cards.removeAt(from));
}
```

A swap can satisfy both guarantees while changing the order of the cards
between the endpoints. The [full move contract](example/list_state.dart)
checks the exact position of those cards too. The list must be growable.
For two-pointer loops see [partitioning by a threshold](example/partition.dart)
and the [proof guide](doc/list_state.md).

### Is the call itself safe?

Add this caller beside `move` in the same file. A missing key can produce
`-1` and a saved index can go stale. The function accepts exactly the valid
pairs. It preserves every card and puts the dragged occurrence in its slot.

```dart
/// @ensures permutation(cards)
/// @ensures result == (0 <= i && i < cards.length && 0 <= j && j < cards.length)
/// @ensures !result || originalIndex(cards[j]) == i
bool tryMove<T>(List<T> cards, int i, int j) {
  if (i < 0 || j < 0 || i >= cards.length || j >= cards.length) return false;
  if (i != j) move(cards, i, j);
  return true;
}
```

Remove `j >= cards.length` and Pur reports `requires_failed` at the call.
Restore the guard and remove just the destination guarantee from `move`.
The helper still passes its permutation check, but `tryMove` can no longer
establish where the card landed. See `callProofs` in `dart run pur --json`
for the [verified calls](doc/composition.md).

### Did the search skip a reading?

This function stops as soon as a sample exceeds the limit. The prefix
`[0, i)` contains everything the loop has already ruled out.

```dart
/// @ensures result == -1 || (0 <= result && result < samples.length && samples[result] > limit)
/// @ensures result != -1 || forall(0, samples.length, (k) => samples[k] <= limit)
/// @ensures forall(0, result, (k) => samples[k] <= limit)
int firstAbove(List<int> samples, int limit) {
  // @invariant 0 <= i && i <= samples.length
  // @invariant forall(0, i, (k) => samples[k] <= limit)
  for (var i = 0; i < samples.length; i++) {
    if (samples[i] > limit) return i;
  }
  return -1;
}
```

Pur infers that `samples.length - i` decreases. Change the guard to
`i <= samples.length` and it reports `index_out_of_bounds`. Stop one
iteration early and the `-1` result fails its postcondition. Use
`dart run pur --json example/invariants.dart` in a checkout to inspect
`loopProofs`. See the [loop guide](doc/invariants.md) for explicit
`@decreases`, read-only lists, assumptions and diagnostics.

### Will tied jobs keep their place?

For a dispatcher, two jobs with priority 3 must stay in arrival order.
Changing `<` to `<=` in the loop below still puts high-priority jobs first,
but reverses ties. Pur reports `sort_stability` on that comparison.

```dart
class const Job(final int priority, final String label);

/// @ensures sorted(jobs, by: (j) => j.priority, descending: true, stable: true)
void dispatch(List<Job> jobs) {
  for (var i = 1; i < jobs.length; i++) {
    final job = jobs[i];
    var j = i;
    while (j > 0 && jobs[j - 1].priority < job.priority) {
      jobs[j] = jobs[j - 1];
      j--;
    }
    jobs[j] = job;
  }
}
```

Pur checks each pass for an arbitrary input length. It tracks individual
occurrences, so accidentally overwriting a job with its neighbor also fails.
Use `dart run pur --json lib` to see the inferred rule. For this loop it is
`insertion`. The [sorting guide](doc/sorting.md) covers other algorithms,
comparator assumptions and how to prove stable ordering with an SDK sort.

### Which shift gets a scan at midnight?

If two shifts both exclude their shared boundary, a parcel scanned at
midnight vanishes from both reports. Describe the intended interval once.

```dart
class Scan(final DateTime at, final String parcelId);

/// @ensures result == scans.where((s) => start <= s.at && s.at < end)
List<Scan> inWindow(List<Scan> scans, DateTime start, DateTime end) =>
    scans.where((s) => !s.at.isBefore(start) && s.at.isBefore(end)).toList();
```

The comment includes the start and excludes the end. Pur compares the actual
predicate with the rule for every possible timestamp and pair of bounds.
Change `!s.at.isBefore(start)` to `s.at.isAfter(start)` and Pur reports
the missed scan at the predicate.

```text
[ensures_failed] inWindow: filter drops an item at s.at == start with start < end. Expected inclusion.
```

Use the same comparisons for a helper that takes `DateTime` parameters.
The [shift example](example/intervals.dart) proves that each scan between
the first start and the last end belongs to exactly one shift. The
[interval guide](doc/verification.md#time-windows) also covers Jiffy,
including the strict endpoints of `isBetween`. Pur checks the comparisons.
Test the code that computes local midnights and changes time zones separately.

### Where did a parcel go?

An API can return both shipped and pending orders. Filtering out pending
orders is intentional. Returning `null` for a shipped parcel also compiles,
and `nonNulls` quietly removes the evidence. Put the rule on the list that
the repository returns.

```dart
/// @ensures case Shipped() => Update(orderId, tracking)
List<Update> updates(List<Event> events) =>
    events.map(toUpdate).nonNulls.toList();

Update? toUpdate(Event event) => switch (event) {
  Shipped(:final orderId, :final tracking) => Update(orderId, tracking),
  Pending() => null,
};
```

Try changing the first arm to `null`. Pur points at the list transformation
and identifies the failing mapper, including its source location when it
lives in a direct local import. Swapping the two string fields also fails.

The [complete example](example/delivery.dart) checks two more places where
data can disappear. On the decoder, `@ensures case shipped() => Shipped(orderId,
tracking)` checks the named `when` callback. At the repository boundary,
require a return with the new updates first.

```dart
/// @sequence events = batch.map(decode).toList()
/// -> recent = updates(events)
/// -> return Timeline([...recent, ...older])
Timeline timeline(List<Response> batch, List<Update> older) {
  final decoded = batch.map(decode).toList();
  final incoming = updates(decoded);
  return Timeline([...incoming, ...older]);
}
```

Constructing the right timeline and returning a different one fails.
These [structural checks](doc/verification.md#following-a-variant-through-a-list)
apply at each annotated boundary. Test the complete path with representative
responses, including required and intentionally filtered events.

### Save a failing test

An invoice due today has zero overdue days. Put this in `lib/invoices.dart`.

```dart
/// @ensures result == days.where((x) => x > 0).length
int countOverdue(List<int> days) {
  var count = 0;
  for (final day in days) {
    if (day > 0) count++;
  }
  return count;
}
```

Pur checks the empty list and the update after any prefix. Try changing
`day > 0` to `day >= 0`. With `test` in your dev dependencies, run

```sh
dart run pur --generate-regressions lib/invoices.dart
dart test test/pur_regressions
```

The first command exits with status 1 and saves an assertion equivalent to
`expect(countOverdue([0]), 0)`. The test observes 1. Restore the strict
comparison and rerun that test. For a Flutter project with `flutter_test`
use `flutter test test/pur_regressions`.

Pur preserves previous tests. It can replay public integer functions,
supported reductions and callback counts with concrete inputs. An abstract
induction state can fail verification without yielding a runnable test.
See [how induction and replay work](doc/induction.md).

### How often is a callback invoked?

```dart
extension InvoiceKeys<T> on Iterable<T> {
  /// @ensures calls(selector) == length
  List<int> computeKeys(int Function(T) selector) =>
      [for (final item in this) selector(item)];
}
```

Pur follows early returns, copies made with `toList()` and one direct
top-level helper. This is how the [KTX regression](https://github.com/glynskyi/pur/tree/main/tool/ktx#one-contract-two-implementations)
checks the public `sortedBy` method. The proof covers the total number of
calls on normal returns. Check order, arguments and exceptions separately.
For a [repository write](example/reductions.dart), pair
`@ensures calls(repository.save) == 1` with `@awaits repository.save`.

### Would a different loop return the same items?

Page offsets start at zero. Display numbers start at one. Keep valid offsets
in order, including duplicates. A length check would miss a wrong page.

```dart
/// @ensures result == [for (final x in offsets) if (0 <= x && x < count) x + 1]
List<int> pageNumbers(List<int> offsets, int count) =>
    offsets.where((v) => v < count && v >= 0).map((v) => 1 + v).toList();
```

Change `v >= 0` to `v > 0`. Pur finds the missing page for `element=0`.
The [loop version](example/collections.dart) uses a local and `add`.
Both forms translate to the same decision and value for an arbitrary
input item. Pur also checks that the increment fits a signed 64-bit integer.

To see the equations for a function, run
`dart run pur --translate=pageNumbers example/collections.dart` in a checkout.
This inspection command also works on unannotated code. Run the normal
contract check to verify a claim. See [AST translation](doc/translation.md)
for supported syntax, the proof and its assumptions.

### Lists and grouped totals

Eight departures are scheduled. Even an empty departure needs a row.
Two bookings for three seats each should add six seats to the report.

```dart
class const Booking(final int slot, final int seats);
class const Departure(final int slot, final int occupied);

/// @requires input.every((b) => 1 <= b.slot && b.slot <= 8)
/// @ensures result.length == 8
/// @ensures result[i].slot == i + 1
/// @ensures result.sum(occupied) == input.sum(seats)
List<Departure> departures(List<Booking> input) {
  final output = <Departure>[];
  for (var slot = 1; slot <= 8; slot++) {
    final group = input.where((b) => b.slot == slot);
    output.add(Departure(slot, group.fold<int>(0, (n, b) => n + b.seats)));
  }
  return output;
}
```

Change both the loop limit and expected length to 7, keeping the input
range intact. Pur finds the missing case `slot=8`. Change the fold to
`group.length` and the total check fails even though all eight rows exist.
These checks use the built-in solver by default.

`sum(field)` is contract syntax. It tracks the contribution of each item
through supported transformations. It assumes sums fit in an integer and
callbacks have no side effects. Keep tests for overflow, labels and
upstream filtering. See [the collection rules](doc/collections.md) and
[runnable code](example/collections.dart) for a report grouped first by
hour and then by sales channel.

The [KTX verification study](https://github.com/glynskyi/pur/tree/main/tool/ktx)
checks models of all 242 public members of KTX 2.2.1. It also reproduces
the 2.2.0 singleton selector bug and verifies the fix in 2.2.1. The study uses the
shared collection translator for 22 implementations. Its KTX-specific
contracts run separately from the Pur CLI.

### What if the grand total is right?

A shop earns 40 online and 60 in store. Swapping the two categories
still gives 100. Check the total and the label for each channel together.

```dart
/// @ensures result.sum(amount) == sales.sum(cents)
/// @ensures case Online() => Revenue(channel: .web)
/// @ensures case InStore() => Revenue(channel: .shop)
List<Revenue> byChannel(List<Sale> sales) {
  return Channel.values.map((channel) {
    final group = switch (channel) {
      .web => sales.whereType<Online>(),
      .shop => sales.whereType<InStore>(),
    };
    return Revenue(channel, group.fold<int>(0, (n, sale) => n + sale.cents));
  }).toList();
}
```

The case pattern names the **stored field**. It works even when the
constructor takes positional arguments. Pur checks the type selected
by each arm and follows the current enum value into that field.

Run `dart run example/regressions.dart` from a checkout after `dart pub get`.
The [demo](example/regressions.dart) swaps the two groups in memory. The
sum passes. With the case rules, Pur reports `expected Online under
Channel.web, found it under Channel.shop`. No external solver is needed.

### Scalar value contracts

An event at midnight should appear in exactly one day. In
[rules.dart](example/rules.dart), `matchingWindows` counts the intervals
that include an event. The three bounds can be any ordered timestamps,
even on days of different lengths. Changing `split <= time` to `split < time`
excludes the boundary from both intervals. Run `dart run example/regressions.dart`
to see Pur find `time=0, start=-1, split=0, end=1, result=0`.

Start with a small, synchronous business rule. Use explicit `int`, `bool` or same-file enum
types, final locals, `if`, early returns, ternaries, comparisons, boolean
operators, `+`, `-` and multiplication by a constant. Same-file enum getters
also support `index` and simple `switch (this)` expressions. Pur checks all
combinations of enum inputs within its [limits](doc/verification.md).

```dart
/// @requires amount >= 0 && amount <= credit
/// @ensures result == credit - amount
int debit(int credit, {required int amount}) => credit - amount;

/// @requires credit >= 0 && price >= 0
/// @ensures result == (price > credit ? credit : credit - price)
int purchase(int credit, int price) {
  if (price > credit) return credit;
  return debit(credit, amount: price);
}
```

Delete the guard in `purchase` and Pur reports `requires_failed` at the call
to `debit` with `credit=0, price=1`. It checks the helper body using the
caller's path conditions. See [composition.dart](example/composition.dart)
for a second example comparing severity levels by a verified getter.

Use `dart run pur --modular --json` to check whether the declared
postconditions of `debit` suffice for `purchase`. Imported helpers and loop
and list state proofs already use this rule. Pur follows top-level functions
and static methods in the same package. See [the scope and build_runner option](doc/composition.md).

The scalar checker uses native signed 64-bit integers for Dart operations. It reports
possible intermediate overflow, conflicting preconditions, unsupported
operations and inconclusive checks as failures. Arithmetic in comments uses
mathematical integers. The model does not cover JavaScript number rounding,
floating point, general loops, arbitrary mutable state or recursion. The
separate [reduction and call-count checks](doc/induction.md) support specific
loop forms and direct callback helpers.

### Products and SMT solvers

When both factors vary, ask a solver to check the price calculation. Pur
treats final `int` and `bool` fields declared in a primary constructor as
inputs to an instance getter.

```dart
class const OrderLine(final int units, final int unitPrice) {
  /// @requires units >= 1 && units <= 100
  /// @requires unitPrice >= 0 && unitPrice <= 5000
  /// @ensures result == units * unitPrice
  /// @ensures result >= 0 && result <= 500000
  int get total => units * unitPrice;
}
```

Save this as `lib/order_line.dart`. Install the
[Z3](https://github.com/Z3Prover/z3/releases) or
[cvc5](https://github.com/cvc5/cvc5/releases) executable on the development
machine or CI runner and put it on PATH. The app ships no solver.

```sh
dart run pur --solver=z3 --require-contracts lib/order_line.dart
```

Try returning `(units + 1) * unitPrice`. Pur reports a concrete order that
would be overcharged. The bounds above are assumptions. Validate them when
creating the order. The getter proof covers only orders within those bounds.

| CLI flag | Solver selection |
| --- | --- |
| `--solver=builtin` | Default. Linear integer arithmetic and finite choices, no external process |
| `--solver=z3` | Require Z3 on PATH |
| `--solver=cvc5` | Require cvc5 on PATH |
| `--solver=auto` | Try Z3, then cvc5, then the built-in checker if both are missing |

Use an explicit backend in CI. `--timeout-ms=5000` sets the default deadline
of five seconds per external query. An unknown answer, timeout or unsupported
operation fails the check. Workflow checks such as `@emits` remain structural.
See [solver setup and failure modes](doc/solvers.md) for builder options and
the asynchronous Dart API.

### Repositories and use cases

#### Can the next screen read the write?

You pin the first article for offline use. The app says it succeeded, but
the reading list is empty. A common cause is updating an existing entry
with `map`. Given an empty list, the callback never runs.

The [offline reading list](example/cache.dart) puts three requirements
in a single sequence. Download an article, include it in the write even
on an empty shelf, then return that same article.

```dart
/// @sequence fresh = await download(id)
/// -> await replace(account, (rows) => rows.contains(fresh))
/// -> return fresh
Future<Article> pin(String account, String id) async {
  final article = await download(id);
  final old = saved(account);
  final batch = [...old.where((a) => a.id != id), article];
  await replace(account, batch);
  return article;
}
```

The predicate in the comment describes the list passed to `replace`.
Pur looks for the article as an unconditional element. Replace the list
literal with `old.map((a) => a.id == id ? article : a).toList()` and
Pur points to the empty input that can lose the write.

Two more checks cover the storage boundary.

- Put `/// @ensures sameKey(saved, replace)` above the class. If the
  reader uses `'saved/$account'` and the writer uses `'archive/$account'`,
  Pur reports `key_mismatch` even when both locals are called `key`.
- Put `/// @awaits store.synchronized -> store.put` above `replace`.
  Return or await the outer future and directly await the write inside
  its async callback. Choose a wrapper that waits for its callback.

Run `dart run example/cache.dart` and `dart run example/regressions.dart`
in a checkout. The [repository guide](doc/repositories.md#what-completion-promises)
covers delayed writes, rejected writes and concurrent updates. These
structural checks cannot establish durability or atomicity.

#### Following a server response

The server normalizes a note before returning it. Both `cache.put(draft)`
and `cache.put(saved)` compile, and both can run in the correct order. The
offline view needs the server version.

```dart
/// @sequence canonical = await api.save(draft)
/// -> await cache.put(canonical) -> notify()
Future<void> save(String draft, void Function() notify) async {
  final saved = await api.save(draft);
  await cache.put(saved);
  notify();
}
```

Try changing `cache.put(saved)` to `cache.put(draft)` in
[workflows.dart](example/workflows.dart). Pur reports `argument_mismatch`
at the write. `canonical` is a name in the comment. Pur binds it to the
actual `final` declaration, so renaming `saved` in Dart is safe.

Omit parentheses to check just the call name. Use `f()` for no arguments,
`f(key, _)` to ignore one value or `f(id: event.id)` to check a named argument.
Pur compares ordinary identifiers by spelling. It follows bound labels
through simple final aliases. It cannot detect mutation inside the object.

For a cache-first stream, make both events explicit.

```dart
/// @sequence cached = await read(key) -> yield cached
/// -> fresh = await fetch(key) -> await write(key, fresh) -> yield fresh
Stream<String> watch(String key) async* {
  final previous = await read(key);
  yield previous;
  final next = await fetch(key);
  await write(key, next);
  yield next;
}
```

The sequence checks every normal path through a fully consumed stream.
Returning early, yielding the cached value twice or dropping the write's
`await` fails the check. Test cancellation, write failures and the actual
storage implementation separately.

When a step is optional, use `/// @awaits cache.put`. Each named call must
appear at least once and be awaited directly wherever it occurs. Skipping the
write on some paths is allowed. The rule leaves the order open.

### Can a declined write still show “Saved”?

A server can send both a payload and an error. It can also reject a write
without throwing. State which fields must hold for the UI to report success.

```dart
/// @sequence await api.save(id) -> emit(Saved(id))
/// @success Saved from api.save when !reply.hasError && reply.accepted
Future<void> save(int id, void Function(Outcome) emit) async {
  final response = await api.save(id);
  if (response.hasError || !response.accepted) throw StateError('Declined');
  emit(Saved(id));
}
```

Remove `|| !response.accepted` and the sequence still passes. The success
rule reports `success_unproved` with a possible reply. `reply` always denotes
the value of the selected await, regardless of its Dart variable name.
Use `@on` separately to specify the handling of an exception.

The [five-file example](example/confirmation/lib/workflow.dart) follows the
same write through a use case, a repository and a checked extension getter.
It covers a BLoC-style emitter and a sealed result. Read the
[proof boundary and replay guide](doc/success.md) before choosing a rule.

### Result or exceptions?

Choose based on what the caller needs to do. A sealed result works well when
a screen needs an exhaustive choice of states. An exception works well when
an outer layer owns recovery. Make the policy for a specific failure explicit
either way.

In the [catalog example](example/catalog/lib/inventory.dart) two clients
use the same repository. The BLoC protects the success and failure paths
together.

```dart
/// @sequence try items = await _load.run(store) -> emit(Ready(items))
/// @sequence expanded items = await _api.fetch(store) -> emit(Ready(items))
/// @on _api.fetch -> emit(Failed(error))
Future<void> refresh(int store, void Function(Inventory) emit) async {
  try {
    final products = await _load.run(store);
    emit(Ready(products));
  } catch (cause) {
    emit(Failed(cause));
  }
}
```

The other client returns a sealed value. Its rule is
`@on _api.fetch -> return Failed(error)`. If an intermediate layer
catches the error and returns an empty list, both callers lose their proof.
See [how failure paths work](doc/failures.md) for what the check assumes
about external calls and dispatch.

For a **local typed handler**, name the exception and call directly.

```dart
/// @on TimeoutException from api.fetch -> return Failure
Future<Result<List<String>>> asResult() async {
  try {
    return Success(await api.fetch());
  } on TimeoutException {
    return Failure('Try again');
  }
}
```

Use `-> throw CatalogUnavailable` to translate or `-> rethrow` to preserve the
exception. The checker also catches `return api.fetch()` in place of
`return await api.fetch()`. A future that fails later could otherwise bypass
the handler. Other exceptions and failures inside a handler may still escape.
For a sealed result, check the handoff to the UI too.

```dart
/// @ensures case Success() => Products(value)
/// @ensures case Failure() => RetryView(reason)
CatalogView present(Result<List<String>> result) => switch (result) {
  Success(:final value) => Products(value),
  Failure(:final reason) => RetryView(reason),
};
```

Dart checks exhaustiveness. Pur also catches a failure mapped to an empty
catalog or a branch that discards the reason. Follow the view through to
the route that a user needs for recovery.

```dart
/// @ensures case RetryView() => '/catalog/retry'
String? retryRoute(CatalogView view) {
  if (view is RetryView) return '/catalog/retry';
  return null;
}
```

Changing the guard to `view is Products` fails the rule, even if the
string stays the same. The rule covers the selected branch. Test the
other view and the actual navigation separately. See [the full example](example/errors.dart) and the
[repository guide](doc/repositories.md).

### BLoC

#### Which request wins?

A customer selects parcel B while a background poll for parcel A is
pending. B loads first. A times out. Should the screen switch to an error?

Put `/// @ensures latest(Track, Poll)` above the BLoC class when the
two event types share one result. Removing the guard from the error path
in [the tracking example](example/events.dart) produces `stale_emit` at
the exact `emit` where A can replace B. Run `dart run example/regressions.dart`
from a checkout to see it.

* **One registration** can use `/// @ensures latest(Search)` with
  `on<Search>(..., transformer: restartable())`. The transformer suppresses
  the cancelled handler's emissions. With the concurrent default,
  `emit.isDone` alone cannot tell that a newer search has started.
* **Separate registrations** run independently, even with `restartable()` on
  both. Give the class an `int _revision = 0;` field. In each handler,
  capture `final request = ++_revision;` before the first await or emission.
  Guard every response, including the catch path.

```dart
final request = ++_revision;
try {
  final city = await locate(event.parcel);
  if (request != _revision) return;
  emit(Located(event.parcel, city));
} on Exception catch (error) {
  if (request != _revision) return;
  emit(TrackingFailed(error));
}
```

**A skipped refresh can still cancel a load.** With `restartable()`, the
previous emitter is cancelled before the new handler checks the state.
A timer tick that immediately returns can leave the screen loading. Pur
reports `cancelled_request`. Filter the tick before `add`, or use concurrent
handlers and skip the tick before incrementing the shared number.

This check covers direct emissions for the listed events. It cannot stop
an HTTP request or protect a cache write. See [the supported control flow
and assumptions](doc/verification.md#latest-request-wins).

#### Event order and recovery

Put `/// @transformer AddItem sequential` on the class. The checker
looks for `on<AddItem>(..., transformer: sequential())` in the constructor.
It understands direct imports of
[bloc_concurrency](https://pub.dev/packages/bloc_concurrency), including
prefixes, and supports `sequential`, `restartable`, `droppable` and `concurrent`.

Each registration has its own event bucket. Two sequential registrations may
overlap. A handler can also start work it never awaits. Use a shared event
type when writes must share a queue, and test the actual scheduling.

Protect a handler's success and recovery paths separately. Here is the
[balance example](example/events.dart).

```dart
/// @awaits read
/// @sequence try amount = await read() -> emit(Loaded(amount))
/// @emits Loading -> Loaded
/// @emits catch Loading -> Failed
Future<void> _refresh(Refresh event, Emitter<Balance> emit) async {
  emit(Loading());
  try {
    final cents = await read();
    emit(Loaded(cents));
  } on Exception catch (error) {
    emit(Failed(error));
  }
}
```

`@sequence try` checks normal exits from the final `try` body. It catches
`Loaded(0)` even when the state names are right. The loading step before
`try` and the error path have separate coverage through `@emits`. For an
early exit with no emission, write `@emits none | Loaded`. Test exceptions
that escape the handler, cancellation and actual stream events.

## Run in CI

```sh
dart analyze
dart run pur --require-contracts
dart test
```

The CLI defaults to `lib/`. Pass files or directories to change the scope.
`--require-contracts` fails an empty scan. `--json` emits a single report with
`files`, `clauses`, `solver`, `queries`, `passed` and `issues`. Successful checks
can include `sortProofs`, `loopProofs`, `listProofs`, `callProofs`, `sequenceProofs`,
`failureProofs` and `successProofs`. Issues can include a concrete
`counterexample` or a symbolic `reply`. With `--generate-regressions`, check
`regressions` and `skippedRegressions` too. Exit status 0 means success, 1 means
a failed check, 64 means invalid options and 66 means an input error.

To catch a deleted or weakened rule even when the code still passes, review
`dart run pur --list`, run `dart run pur --write-lock` and commit `pur.lock`.
Use `dart run pur --check-lock` in CI with the same paths. This also fails an
empty scan. Update the lock locally only when a contract change is intended.
The [example lock](https://github.com/glynskyi/pur/blob/main/pur.lock)
shows the lines a reviewer sees.

If you already use code generation, adding the dev dependency enables the
builder in dependent packages. Run your usual `dart run build_runner build`
or `watch`. The builder checks `lib/` except common generated suffixes and
writes only cache reports. For a quick check of one file, use the CLI.
A filtered build can leave other generators' invalidated outputs missing.
Running `flutter build` by itself does not invoke this checker.

## Examples

| Examples | Cases |
| --- | --- |
| [Invoice](example/main.dart) | Coupon redemption |
| [Time windows](example/intervals.dart) | A timestamp filter and two adjacent shifts with no gaps or duplicate scans |
| [Sorting](example/sorting.dart) | Ticket priorities, in-place ordering and an original-index tie breaker |
| [List updates](example/list_state.dart) | Swap, reverse, increment in place and move a card while preserving the other cards' order |
| [Two-pointer partition](example/partition.dart) | Split readings by a threshold without losing duplicates |
| [Custom loop invariants](example/invariants.dart) | Transfer a fixed total, find the first reading above a limit and detect renamed stops |
| [Loops and call counts](example/reductions.dart) | Overdue invoices, bounded timesheets, peak demand and a single save |
| [Business rules](example/rules.dart) | Stock reservation, page limits, adjacent time windows, team access, retry backoff, delivery estimates |
| [BLoC → use case → repository](example/order_flow/lib/order_bloc.dart) | Follow an order and the matching receipt through four libraries |
| [Composition](example/composition.dart) | Credit checks across calls, alert severity escalation |
| [Collections](example/collections.dart) | Printed quantities, seat totals, enum labels, sales channels, hourly revenue |
| [Parcel tracking](example/delivery.dart) | Decode a response, filter pending orders and return the updated timeline |
| [Detect regressions](example/regressions.dart) | Drop a parcel, miss midnight, swap groups or offer retry on the wrong view |
| [SMT solver](example/solver.dart) | Verify a line total and find an overcharged order |
| [Workflows](example/workflows.dart) | Cache update, local deletion, optimistic save, cache-first stream |
| [Offline reading list](example/cache.dart) | Key agreement, empty shelf, locked write and returning the stored article |
| [Failure paths](example/catalog/lib/inventory.dart) | Propagation across files, preserving the original object, BLoC versus a sealed result |
| [Confirmed writes](example/confirmation/lib/workflow.dart) | A rejected write, missing payload, partial error and a successful receipt |
| [Repository errors](example/errors.dart) | Failure value, domain exception, rethrow, mapping a result to a view and retry route |
| [BLoC](example/events.dart) | Ordered cart writes, search, parcel selection during a poll, balance refresh and recovery |

From a checkout run `dart pub get`, `dart run pur --require-contracts example`
and `dart test`. With a solver installed, run `dart run example/solver.dart z3`
or `dart run example/solver.dart cvc5` for the solver example. For Codex, copy the repository's
[optional skill](https://github.com/glynskyi/pur/tree/main/skills/pur)
into `.agents/skills/pur/` in your project.

## Scope and inspiration

In [Rattle](https://github.com/anthropics/rattle/blob/main/rattle/docs/GUIDE.md#contracts),
`requires { P }` and `ensures { Q }` sit between a function's signature and
its body. Pur puts those clauses above the signature in Dart comments and
uses Dart expressions such as `result == credit - amount`.
This independent package analyzes a small subset of Dart source. It trusts the
Dart parser, the documented assumptions and its own checker. It provides no
whole-program or machine-code proof. See the [verification model](doc/verification.md)
for limitations, failure modes and the Dart API.
