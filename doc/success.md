# Can this response justify success?

An API can return a well-formed response containing an error, a missing
payload or a negative acknowledgment. Awaiting the call rules out a pending
request. The caller still has to decide which replies count as success.

## Start with one local rule

```dart
/// @sequence await api.save(id) -> emit(Saved(id))
/// @success Saved from api.save when reply.status >= 200 && reply.status < 300 && reply.accepted
Future<void> save(int id, void Function(Outcome) emit) async {
  final r = await api.save(id);
  if (r.status < 200 || r.status > 299 || !r.accepted) {
    throw StateError('Save declined');
  }
  emit(Saved(id));
}
```

Read the second line as “Whenever this handler emits `Saved`, the reply
from `api.save` must have a 2xx status and an affirmative acknowledgment.”
The contract variable `reply` identifies the result of that call. Renaming
`r` leaves the proof intact. Checking an older response loses it.

Change `> 299` to `> 300`. The order of calls is still correct. Pur finds
a reply with `reply.status=300` and `reply.accepted=true`. Checking only the
status would also permit a declined write. Choose conditions from the API
contract. For example, some APIs return `false` for a successful no-op.

| Question | Rule |
| --- | --- |
| Which operation runs, with which arguments and in what order? | [`@sequence`](composition.md#checking-a-workflow-across-files) |
| What must be true of its normal reply before success? | `@success` |
| Where does an exception from that operation go? | [`@on`](failures.md) |

## Follow a real call graph

Try the [confirmation example](../example/confirmation/lib/workflow.dart)
from a checkout of Pur.

```sh
dart pub get
dart run pur --json example/confirmation/lib/workflow.dart
dart example/confirmation/lib/main.dart
```

The [repository](../example/confirmation/lib/repository.dart) receives the
raw response. The [use case](../example/confirmation/lib/submit.dart) and
the BLoC await `Future<void>`. They never see the acknowledgment directly.
The BLoC can still require it.

```dart
/// @sequence try await _submit.run(id) -> emit(Saved(id))
/// @success Saved from _api.send via CheckedResponse.checked
/// when reply.error == null && reply.data != null && reply.data.accepted
/// @on _api.send -> emit(Failed(error))
Future<void> save(int id, void Function(Outcome) emit) async {
  try {
    await _submit.run(id);
    emit(Saved(id));
  } catch (e) {
    emit(Failed(e));
  }
}
```

The proof crosses two separate boundaries.

1. `@sequence from RemoteRepository in 'repository.dart'` selects the
   implementation of `Repository.save`. Pur checks the binding, the awaits
   and their arguments. The repository checks `if (!receipt.accepted) throw …`.
2. `via CheckedResponse.checked` selects the [extension getter](../example/confirmation/lib/response.dart)
   that produced `receipt`. Pur reads its body, checks the error guard
   and follows `return data!`. This establishes that the error is absent
   and the payload exists. The field checked in the repository now refers
   to `reply.data.accepted`.

For a sealed Result, use the same success rule with the final step
`return Saved(id)` and a handler such as `@on _api.send -> return Failed(error)`.
The [executable](../example/confirmation/lib/main.dart) checks both adapters
with delayed replies, including a partial response with data and an error.

## Replay a counterexample

Remove the rejection of `!receipt.accepted` in the repository. Check only
`workflow.dart` again. Both callers lose their success proof. An issue
can contain these fields.

```json
{
  "code": "success_unproved",
  "reply": {
    "reply.data": "present",
    "reply.data.accepted": "false",
    "reply.error": "null"
  }
}
```

The same map is available as `ContractIssue.reply` in Dart. These strings
describe a partial symbolic assignment. Construct a response with your
actual DTO or parser and send it through a fake transport. For example,
after checking the model's payload and error fields, an adapter test can
pass `bool.parse(issue.reply!['reply.data.accepted']!)` into the receipt
constructor. Keep the missing-payload case separate. A model can include
values ruled out by a schema or relationships outside the checked code.

Inspect `successProofs` in CLI JSON, the builder report or `ContractReport`.
Each proof identifies the await, dispatch choices, checked guard locations,
required condition and final publication. Editing only the getter can
invalidate a caller's incremental build. Commit `pur.lock` to detect a
removed or weakened rule as well.

## What is proved

Pur translates each rejection guard into a requirement for continuing
past it. For `if (bad) throw …` the test must evaluate to false. An eager
null assertion must observe a present value. Pur checks that the guard
conditions have a model and that combining them with a violated
postcondition has none. It also rejects a condition true for every
modeled reply. This checks a necessary condition for publishing success.
A reply that meets it might still encounter a later failure.

The built-in checker, Z3 and cvc5 receive the same obligations. A nullable
flag can be true, false or absent. For `bool? accepted`, the check
`if (r.accepted == false) throw …` still permits null. Use
`if (r.accepted != true) throw …` when only true is acceptable.
Integer fields support comparisons to integer literals and retain their
own presence information. The status rule assumes an integer status code.

| Finding | What to inspect |
| --- | --- |
| `success_source` | Missing, repeated or detached operation |
| `success_outcome` | Wrong, duplicate, early or indirect publication |
| `success_guard` | Guard on another object or an unsupported check |
| `success_getter` | Unread, unavailable or unsupported extension getter |
| `success_unreachable` | Contradictory guards with no modeled success |
| `success_unproved` | A reply can satisfy the guards and break the requirement |
| `unproved_callee` | A linked implementation lost its local proof |

### Scope and assumptions

- Start with one local `@sequence` per checked procedure. Use typed async
  blocks, direct awaits, eager final locals and a unique named leaf.
  Pur follows direct forwarding with `return await` or a captured result.
  A helper may rethrow. A helper that recovers inside a catch requires a
  separate policy. Use one terminal untyped catch at the root if needed.
- Publish a direct `emit(Saved(...))` or `return Saved(...)` as the last
  normal step. Use a single occurrence of the variant in the body and
  construct distinct variants directly on other exits. Pur uses simple
  capitalized constructor names. It assumes these construct the stated
  variants and the emitter is the only publisher. Aliases, constructor
  internals, callbacks and effects in other handlers need separate review.
- Use ordinary stable reply fields, comparisons with `null`, Boolean or
  integer literals, `!`, `&&`, `||` and direct throw guards without an
  `else`. The getter form accepts a named synchronous extension with
  zero or more such guards and a field return, optionally with `!`.
  Use an unconditional getter read. A short-circuited read cannot establish
  its checks on every path.
- Run `dart analyze`. The AST checker assumes well-typed Dart, ordinary
  primitive operations, stable reads, and the specified repository and
  extension dispatch. Verify these choices against the actual dependency
  registrations. The selected leaf, wildcard arguments, server semantics,
  durable writes, delays and races remain outside the implication.
