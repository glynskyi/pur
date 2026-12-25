part of 'verifier.dart';

// Only explicit snapshot contracts opt into writes. Other loop proofs retain
// their read-only semantics, including functions with multiple list inputs.
bool usesListState(List<Clause> header, LoopRules rules) {
  final marker = RegExp(r'\b(?:permutation|originalIndex|old)\s*\(');
  return [...header, ...rules.values.expand((cs) => cs)].any(
    (c) =>
        const {
          'requires',
          'ensures',
          'invariant',
          'decreases',
        }.contains(c.kind) &&
        marker.hasMatch(c.text),
  );
}

enum _Operation { set, insert, removeAt }

/// A persistent version of a list. A saved element continues to refer to the
/// version on which it was read, even after an overwrite.
final class _Edit(
  final _ListInput previous,
  final _Operation op,
  final Linear index,
  final Object? item,
  final Linear? weight,
);

extension _Updates on _Verifier {
  Object scalar(Object x) {
    if (x is _Item &&
        const {'int', 'String', 'bool'}.contains(x.list.element)) {
      return memory.value(x.list.column, x.list.element, x.index);
    }
    return x;
  }

  Object oldValue(MethodInvocation call, _State s, Clause c) {
    if (call.argumentList.arguments case [Expression arg]
        when c.kind != 'requires') {
      // Function inputs and a surrounding mathematical binder are visible.
      // Program locals at a loop head have no value at function entry.
      final scope = {...inputs};
      final bound = binder;
      if (bound != null) scope[bound] = s.env[bound]!;
      final snapshot = _State(scope, s.facts);
      return eval(arg, snapshot, c);
    }
    fail(
      c.offset,
      'invalid_contract',
      'Use old(expression) in a postcondition or loop rule.',
    );
  }

  bool isPermutation(Clause c) {
    if (!listState) return false;
    final e = parse(c);
    if (e is! MethodInvocation ||
        e.target != null ||
        e.methodName.name != 'permutation') {
      return false;
    }
    final args = e.argumentList.arguments;
    if (e.typeArguments == null &&
        !e.isCascaded &&
        (args.length == 1 || args.length == 2) &&
        args.first is SimpleIdentifier &&
        args.first.toSource() == subject &&
        (args.length == 1 || args.last.toSource() == 'old($subject)')) {
      return true;
    }
    fail(
      c.offset,
      'invalid_contract',
      'Write permutation($subject) or permutation($subject, old($subject)).',
    );
  }

  // Associate an arbitrary, unobservable integer weight with each occurrence.
  // The change in their sum is zero for ALL weights iff all multiplicities
  // are preserved (choose a unit weight on any one occurrence). Freshly
  // manufactured elements get independent weights, even for equal values.
  Fact preserved(_State s, _ListInput before) {
    final now = s.env[subject]! as _ListInput;
    return equal(now.length, before.length).and(equal(now.delta, before.delta));
  }

  void provePermutation(
    _State s,
    _ListInput before,
    int at, {
    bool step = false,
  }) {
    prove(
      s,
      preserved(s, before),
      at,
      'list_permutation',
      step
          ? 'A continuing iteration may lose or duplicate an occurrence of $subject.'
          : 'Cannot preserve every input occurrence of $subject exactly once on this exit.',
    );
  }

  Linear position(Expression e, _State s, _ListInput list) {
    final i = integer(eval(e, s), e.offset);
    if (i.terms.keys.any(memory.cells.containsKey)) {
      reject(e, 'Use a scalar index.');
    }
    prove(
      s,
      le(zero, i).and(lt(i, list.length)),
      e.offset,
      'index_out_of_bounds',
      'Cannot establish 0 <= ${e.toSource()} < $subject.length.',
    );
    return i;
  }

  _State edit(_State s, _Operation op, Linear ix, Object? item, int offset) {
    final list = s.env[subject]! as _ListInput;
    final version = '@${symbols++}';
    final removed = op == _Operation.insert
        ? zero
        : memory.weight(_Item(list, ix));
    final Linear? weight;
    if (op == _Operation.removeAt) {
      weight = null;
    } else if (item is _Item && item.list.id == subject) {
      weight = memory.weight(item);
    } else if (list.element == 'int' && item is Linear ||
        list.element == 'bool' && item is Fact) {
      weight = fresh();
    } else {
      fail(
        offset,
        'unsupported',
        'Write a saved list element or a scalar of the element type.',
      );
    }
    final length = switch (op) {
      _Operation.set => list.length,
      _Operation.insert => checked(list.length + one, s, offset),
      _Operation.removeAt => list.length - one,
    };
    operations.add(op == _Operation.set ? '[]=' : op.name);
    memory.edits[version] = _Edit(list, op, ix, item, weight);
    return s.bind(
      subject,
      _ListInput(
        subject,
        list.element,
        length,
        version,
        list.delta + (weight ?? zero) - removed,
      ),
    );
  }

  bool isCall(Expression e, String method) =>
      e is MethodInvocation &&
      e.target is SimpleIdentifier &&
      e.target!.toSource() == subject &&
      e.operator?.lexeme == '.' &&
      e.typeArguments == null &&
      e.methodName.name == method;

  (_State, _Item) remove(MethodInvocation call, _State s) {
    final list = s.env[subject]! as _ListInput;
    if (call.argumentList.arguments case [Expression index]) {
      final ix = position(index, s, list);
      final item = _Item(list, ix);
      return (edit(s, _Operation.removeAt, ix, null, call.offset), item);
    }
    reject(call, 'Use removeAt(index).');
  }

  _State insert(MethodInvocation call, _State s) {
    if (call.argumentList.arguments case [
      Expression index,
      Expression element,
    ]) {
      // Dart evaluates arguments left-to-right. Evaluate the destination now,
      // but check it against the length after the second argument runs.
      final ix = integer(eval(index, s), index.offset);
      if (ix.terms.keys.any(memory.cells.containsKey)) {
        reject(index, 'Use a scalar index.');
      }
      final Object item;
      if (isCall(element, 'removeAt')) {
        (s, item) = remove(element as MethodInvocation, s);
      } else {
        item = eval(element, s);
      }
      final list = s.env[subject]! as _ListInput;
      prove(
        s,
        le(zero, ix).and(le(ix, list.length)),
        index.offset,
        'index_out_of_bounds',
        'The destination must be between zero and $subject.length at insertion, inclusive.',
      );
      return edit(s, _Operation.insert, ix, item, call.offset);
    }
    reject(call, 'Use insert(index, element).');
  }

  _State store(IndexExpression target, AssignmentExpression expr, _State s) {
    if (target.target is! SimpleIdentifier ||
        target.target!.toSource() != subject ||
        target.isCascaded ||
        target.isNullAware ||
        expr.operator.lexeme != '=') {
      reject(expr, 'Use a direct indexed assignment on $subject.');
    }
    final list = s.env[subject]! as _ListInput;
    final ix = position(target.index, s, list);
    return edit(
      s,
      _Operation.set,
      ix,
      eval(expr.rightHandSide, s),
      expr.offset,
    );
  }
}

extension _ReadOverWrite on _Memory {
  // Input occurrences are labelled by their original positions. At a
  // generalized loop head the labels are abstract, like all other columns.
  Linear origin(_Item x) => x.list.revision == null
      ? x.index
      : _read('${x.list.column}.#origin', '#origin', x.index);
  Linear relative(_Item x, _ListInput before) => before.revision == null
      ? origin(x)
      : _read('${x.list.column}.#relative', '#relative', x.index);

  Linear weight(_Item x) =>
      _read('${x.list.column}.#weight', '#weight', x.index);

  /// Materialize only the selected cells, after instantiating quantifiers.
  /// Every dependency is on an older version. The congruence pass that
  /// follows also covers indices introduced by these read-over-write rules.
  void expandEdits(List<Fact> facts) {
    final pending = _names(facts).toList();
    final seen = <String>{};
    void add(Fact f) {
      if (f == yes) return;
      facts.add(f);
      final names = <String>{};
      f.collect(names, {});
      pending.addAll(names.where((n) => !seen.contains(n)));
    }

    while (pending.isNotEmpty) {
      final id = pending.removeLast();
      if (!seen.add(id)) continue;
      if (seen.length > 768) {
        throw const Inconclusive('Too many dependent list reads.');
      }
      final cell = cells[id];
      if (cell == null) continue;
      pending.addAll(cell.index.terms.keys.where((id) => !seen.contains(id)));
      final column = cell.column.split('.').first;
      final suffix = cell.column.substring(column.length);
      final i = cell.index;
      Linear read(_ListInput list, Linear ix) => cell.type == '#origin'
          ? origin(_Item(list, ix))
          : _read('${list.column}$suffix', cell.type, ix);
      if (permutations[column] case final before?) {
        // For each selected output cell the callee's local index points
        // into its input. Transport values, fields, weights and the caller's
        // own original index along that map, only for in-range reads.
        final local = before.revision == null
            ? _read('$column.#origin', '#origin', i)
            : _read('$column.#relative', '#relative', i);
        final valid = le(zero, i).and(lt(i, before.length));
        if (cell.value == local) {
          add(valid.implies(le(zero, local).and(lt(local, before.length))));
        } else {
          add(valid.implies(equal(cell.value, read(before, local))));
        }
        continue;
      }
      final edit = edits[column];
      if (edit == null) continue;
      final at = edit.index;
      Fact previous(Linear ix) => equal(cell.value, read(edit.previous, ix));
      Fact stored() {
        if (cell.type == '#weight') return equal(cell.value, edit.weight!);
        return switch (edit.item) {
          _Item(:final list, :final index) => equal(
            cell.value,
            read(list, index),
          ),
          // A computed scalar carries no provable link to an input slot.
          _ when cell.type == '#origin' => yes,
          Linear x when cell.type == 'int' => equal(cell.value, x),
          Fact b when cell.type == 'bool' => le(one, cell.value).iff(b),
          _ => throw const Inconclusive('Unsupported list projection.'),
        };
      }

      switch (edit.op) {
        case _Operation.set:
          final hit = equal(i, at);
          if (hit != no) add(hit.implies(stored()));
          if (hit != yes) add(hit.not.implies(previous(i)));
        case _Operation.removeAt:
          add(lt(i, at).implies(previous(i)));
          add(le(at, i).implies(previous(i + one)));
        case _Operation.insert:
          add(lt(i, at).implies(previous(i)));
          add(equal(i, at).implies(stored()));
          add(lt(at, i).implies(previous(i - one)));
      }
    }
  }
}
