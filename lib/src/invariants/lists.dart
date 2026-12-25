part of 'verifier.dart';

final class _ListInput(
  final String id,
  final String element,
  final Linear length, [
  final String? revision,
  final Linear? change,
]) {
  String get column => revision ?? id;
  Linear get delta => change ?? zero;
}

final class _Item(final _ListInput list, final Linear index);
final class _Label(final String type, final Linear token);
final class _Cell(
  final String column,
  final String type,
  final Linear index,
  final Linear value,
);

final class _All(
  final Fact claim,
  final Linear lo,
  final Linear hi,
  final Linear witness,
  final Fact predicate,
  final bool summary,
) {
  Fact contains(Linear index) => le(lo, index).and(lt(index, hi));
}

extension _Lists on _Verifier {
  Object select(Object target, String field, int at) {
    if (target is _ListInput) {
      switch (field) {
        case 'length':
          return target.length;
        case 'isEmpty':
          return equal(target.length, zero);
        case 'isNotEmpty':
          return lt(zero, target.length);
      }
    }
    if (target is _Item) {
      final type = fieldType(target.list.element, field);
      if (const {
        'double',
        'num',
        'dynamic',
        'Object',
      }.contains(type.replaceAll('?', ''))) {
        fail(at, 'unsupported', 'Use fields with stable, reflexive equality.');
      }
      return memory.value('${target.list.column}.$field', type, target.index);
    }
    fail(
      at,
      'unsupported',
      'Read a list length or a final, typed field of an indexed element.',
    );
  }

  Fact all(MethodInvocation call, _State s, Clause spec) {
    Never invalid() => fail(
      spec.offset,
      'invalid_contract',
      'Use forall(lo, hi, (i) => condition), without nesting.',
    );
    if (quantifying) invalid();
    quantifying = true;
    try {
      final args = call.argumentList.arguments;
      if (args case [
        Expression lo,
        Expression hi,
        FunctionExpression(
          typeParameters: null,
          parameters: FormalParameterList(parameters: [final index]),
          body: ExpressionFunctionBody(
            :final expression,
            isAsynchronous: false,
          ),
        ),
      ]) {
        final id = index.name?.lexeme;
        if (id == null ||
            index.type != null ||
            index.isNamed ||
            index.isOptional ||
            index.functionTypedSuffix != null) {
          invalid();
        }
        freshName(id, spec.offset, s);
        final start = integer(eval(lo, s, spec), spec.offset),
            end = integer(eval(hi, s, spec), spec.offset);
        final k = fresh(), q = fresh(), claim = le(one, q);
        final bound = s.bind(id, k).assume(le(start, k).and(lt(k, end)));
        binder = id;
        final body = boolean(eval(expression, bound, spec), spec.offset);
        memory.quantifiers[q.terms.keys.single] = _All(
          claim,
          start,
          end,
          k,
          body,
          caller != null,
        );
        return claim;
      }
      invalid();
    } finally {
      quantifying = false;
      binder = null;
    }
  }
}

/// Reads of a fixed input column form an uninterpreted function of the index.
/// Quantifiers are instantiated afresh for each obligation, without sampling
/// inputs or making any assumption about the number of loop iterations.
final class _Memory(final Linear Function() fresh) {
  final choices = <Fact>[];
  final edits = <String, _Edit>{};
  final permutations = <String, _ListInput>{};
  final cells = <String, _Cell>{};
  final quantifiers = <String, _All>{};
  final _byIndex = <(String, String), Linear>{};

  String _key(Linear x) {
    final terms = x.terms.keys.toList()..sort();
    return [x.constant, for (final k in terms) '$k=${x.terms[k]}'].join(',');
  }

  Object value(String column, String type, Linear index) {
    final x = _read(column, type, index);
    return switch (type) {
      'int' => x,
      'bool' => le(one, x),
      _ => _Label(type, x),
    };
  }

  Linear _read(String column, String type, Linear index) =>
      _byIndex.putIfAbsent((column, _key(index)), () {
        final x = fresh();
        cells[x.terms.keys.single] = _Cell(column, type, index, x);
        return x;
      });

  // Replace both bare bound variables and reads such as a[k + 1]. The
  // index language excludes indirect reads, so one substitution suffices.
  Linear _replace(Linear row, String bound, Linear at) {
    var result = row;
    for (final MapEntry(:key, :value) in row.terms.entries) {
      final cell = cells[key];
      if (key == bound) {
        result = result + (at - Linear.variable(key)).scaled(value);
      } else if (cell != null && cell.index.terms.containsKey(bound)) {
        final i = _replace(cell.index, bound, at);
        result =
            result +
            (_read(cell.column, cell.type, i) - cell.value).scaled(value);
      }
    }
    return result;
  }

  Set<String> _names(List<Fact> facts) {
    final names = <String>{}, seen = <Fact>{};
    for (final f in facts) {
      f.collect(names, seen);
    }
    // A read transported through a permutation may itself be indexed by
    // an origin cell. Its defining equations and congruence matter too.
    final pending = names.toList();
    while (pending.isNotEmpty) {
      final cell = cells[pending.removeLast()];
      if (cell == null) continue;
      for (final id in cell.index.terms.keys) {
        if (names.add(id)) pending.add(id);
      }
    }
    return names;
  }

  List<Fact> expand(List<Fact> facts) {
    if (choices.isNotEmpty) facts = [...facts, ...choices];
    if (facts.contains(no) || (cells.isEmpty && quantifiers.isEmpty)) {
      return facts;
    }
    final used = _names(facts);
    final relevant = [for (final name in used) ?quantifiers[name]];
    final extra = <Fact>[];
    final indices = <String, Linear>{};
    void add(Linear i) {
      indices[_key(i)] = i;
    }

    for (final id in used) {
      if (cells[id] case final cell?) add(cell.index);
    }
    if (relevant.isNotEmpty) {
      for (final edit in edits.values) {
        add(edit.index);
        if (edit.item case _Item(:final index)) add(index);
      }
    }
    // A false universal has a fresh witness in range. The binder is private
    // to this occurrence, and so can serve directly as that witness.
    for (final q in relevant) {
      if (!facts.contains(q.claim)) {
        extra.add(
          q.claim.not.implies(q.contains(q.witness).and(q.predicate.not)),
        );
        add(q.witness);
      }
    }
    if (indices.isEmpty) {
      for (final q in relevant) {
        add(q.lo);
      }
    }
    // Visit postconditions from the last call backwards. Reading output
    // slot k can demand a different input slot (e.g. k + 1 after a pop).
    // Only implications entailed by a universal are ever introduced.
    var instances = 0;
    for (final q in relevant.reversed) {
      final requested = indices.values.toList();
      instances += requested.length;
      if (instances > 512) {
        throw const Inconclusive('Too many range instances in a loop proof.');
      }
      for (final at in requested) {
        final inside = q.contains(at);
        if (inside == no) continue;
        final instance = q.predicate.substitute(
          (x) => _replace(x, q.witness.terms.keys.single, at),
        );
        extra.add(q.claim.implies(inside.implies(instance)));
        if (q.summary) {
          for (final id in _names([instance])) {
            if (cells[id] case final cell?) add(cell.index);
          }
        }
      }
    }
    final result = [...facts, ...extra];
    if (edits.isNotEmpty || permutations.isNotEmpty) expandEdits(result);
    final columns = <String, List<_Cell>>{};
    for (final id in _names(result)) {
      final cell = cells[id];
      if (cell == null) continue;
      if (cell.type == 'int') result.add(nativeRange(cell.value));
      final previous = columns[cell.column] ??= [];
      if (previous.length >= 48) {
        throw const Inconclusive('Too many indexed reads in a loop proof.');
      }
      for (final other in previous) {
        result.add(
          equal(
            cell.index,
            other.index,
          ).implies(equal(cell.value, other.value)),
        );
      }
      previous.add(cell);
    }
    return result;
  }
}
