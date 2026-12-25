part of 'sort.dart';

extension on _Sort {
  String induction(List<Statement> code, String list, FunctionBody body) {
    final initial = _Indices(this, list, {}, [-_n, _n - _max]);
    while (code.isNotEmpty && _local(code.first) != null) {
      initial.bind(_local(code.removeAt(0))!);
    }
    final outer = _Sweep.take(initial, code, _pass, body);
    if (code.isNotEmpty) {
      reject(code.first, 'Unexpected statement after the sorting passes.');
    }
    if (outer.guard != null ||
        !_same(outer.count, _n - _one) && !_same(outer.count, _n)) {
      fail(
        outer.site,
        'sort_coverage',
        'Expected n-1 passes, optionally with one empty or redundant pass.',
      );
    }

    final pass = outer.scope;
    final work = outer.body;
    VariableDeclaration? saved;
    while (work.isNotEmpty && _local(work.first, mutable: true) != null) {
      final v = _local(work.first, mutable: true)!;
      if (_local(work.first) == null &&
          _unwrap(v.initializer!) is! IndexExpression) {
        break;
      }
      work.removeAt(0);
      if (_unwrap(v.initializer!) is IndexExpression) {
        saved = v;
        break;
      }
      pass.bind(v);
    }
    if (saved == null &&
        work.length >= 2 &&
        work[1] is ForStatement &&
        _local(work.first, mutable: true) != null) {
      return selection(pass, work, outer.site);
    }
    final inner = _Sweep.take(pass, work, _step, outer.site);
    final width = inner.count;
    // With p complete passes the next input position is p+1. A loop
    // starting at zero can also explicitly process the empty prefix.
    final pivot = _same(outer.count, _n) ? _pass : _pass + _one;
    if (_same(width, pivot)) {
      if (saved != null) {
        _hole(pass, saved, inner, work);
      } else if (work.isNotEmpty) {
        reject(work.first, 'Unexpected statement after insertion.');
      }
      final right = pivot - _step;
      return _provePairs(inner, [
        ('insertion', right - _one, right),
      ], saved?.name.lexeme);
    }
    if (saved != null || work.isNotEmpty || inner.guard != null) {
      reject(
        inner.site,
        'A guarded insertion must visit the entire previous prefix unless the pivot is in order.',
      );
    }
    // A bubble pass must cover the whole unfinished portion. Additional
    // comparisons within an already fixed suffix or prefix are harmless.
    final remaining = _n - _one - _pass;
    final fromSelf = _same(width, remaining + _one);
    if (!fromSelf &&
        (!pass.atMost(remaining, width) || !pass.atMost(width, _n - _one))) {
      fail(
        inner.site,
        'sort_coverage',
        'Each pass must reach the end of the unfinished region without leaving the list.',
      );
    }
    final last = _n - _one;
    return _provePairs(inner, [
      if (!fromSelf) ...[
        ('bubble', _step, _step + _one),
        ('bubbleReverse', last - _step - _one, last - _step),
      ],
      if (_same(width, remaining)) ...[
        ('exchange', _pass, _pass + _one + _step),
        ('exchangeReverse', last - _pass - _one - _step, last - _pass),
      ],
      // Step zero pairs the endpoint with itself. Both slots then hold one
      // occurrence, so the tie branch can only write that occurrence back.
      if (fromSelf) ...[
        ('exchange', _pass, _pass + _step),
        ('exchangeReverse', last - _pass - _step, last - _pass),
      ],
    ], null);
  }

  // Reconstruct a logical permutation by putting the saved element into the
  // hole. At entry this is a no-op. On *every* exit (including zero shifts)
  // the actual assignment must materialize precisely this logical list.
  void _hole(
    _Indices before,
    VariableDeclaration saved,
    _Sweep loop,
    List<Statement> tail,
  ) {
    final key = saved.name.lexeme;
    fresh(saved, key, [before.list, ...loop.scope.bindings.keys]);
    final at = before.slot(saved.initializer!);
    if (!_same(before.value(at.index), loop.count)) {
      fail(
        at,
        'sort_permutation',
        'Save the item immediately after the sorted prefix.',
      );
    }
    if (loop.site is! WhileStatement ||
        tail.length != 1 ||
        tail.single is! ExpressionStatement) {
      reject(
        loop.site,
        'Keep the insertion cursor in scope and fill its hole after the while loop.',
      );
    }
    final assign = (tail.single as ExpressionStatement).expression;
    if (assign is! AssignmentExpression ||
        assign.operator.lexeme != '=' ||
        !_id(_unwrap(assign.rightHandSide), key)) {
      fail(
        assign,
        'sort_permutation',
        'Restore the saved occurrence $key after the loop.',
      );
    }
    final exit = before.during(
      loop.counter,
      loop.forward ? loop.start + _step : loop.start - _step,
      _step,
      loop.count + _one,
    );
    final target = exit.slot(assign.leftHandSide);
    if (!_same(exit.value(target.index), loop.count - _step)) {
      fail(
        target,
        'sort_permutation',
        'Fill the current hole with $key, including on an early exit.',
      );
    }
  }

  String _provePairs(
    _Sweep sweep,
    List<(String, Integer, Integer)> candidates,
    String? saved,
  ) {
    _OutsidePair? last;
    for (final (rule, left, right) in candidates) {
      try {
        for (final sign in [1, -1, 0]) {
          _Exchange(
            this,
            sweep.scope,
            left,
            right,
            saved,
            sign,
          ).prove(sweep, rule == 'insertion');
        }
        if (stable && rule.startsWith('exchange')) {
          fail(
            sweep.site,
            'stability_unproved',
            'A non-adjacent exchange can move an item past another equal key.',
          );
        }
        return rule;
      } on _OutsidePair catch (mismatch) {
        last = mismatch;
      }
    }
    fail(
      last!.at,
      'sort_index',
      'Cannot prove the access stays in the required pair throughout the sweep.',
    );
  }
}

final class _OutsidePair(final IndexExpression at) implements Exception;

// Symbolic execution on two distinct occurrence labels. The actual list may
// contain equal values or even repeated references. Only these two positions
// can change. Sequential assignments read the latest value of each position.
final class _Exchange(
  final _Sort spec,
  final _Indices scope,
  final Integer left,
  final Integer right,
  final String? saved,
  final int sign,
) {
  late final _Order order = _Order(spec, spec.descending ? -sign : sign, -1, {
    ?saved: _Item.right,
  }, read: _read);
  _Item lo = _Item.left;
  late _Item? hi = saved == null ? _Item.right : null;
  bool stopped = false;

  bool _isLeft(IndexExpression expr) {
    final site = scope.slot(expr);
    final value = scope.value(site.index);
    if (_same(value, left)) return true;
    if (_same(value, right)) return false;
    throw _OutsidePair(site);
  }

  _Item _read(IndexExpression e) {
    if (_isLeft(e)) return lo;
    return hi ??
        spec.reject(
          e,
          'Read the saved item instead of the overwritten insertion slot.',
        );
  }

  void prove(_Sweep sweep, bool insertion) {
    final guard = sweep.guard;
    if (guard != null && !order.test(guard)) stopped = true;
    for (final s in sweep.body) {
      if (stopped) break;
      _execute(s);
    }
    if (stopped && !insertion) {
      spec.reject(sweep.site, 'A bubble or exchange pass must complete.');
    }
    final site = guard ?? sweep.body.firstOrNull ?? sweep.site;
    if (saved != null) {
      if (stopped) {
        hi = _Item.right; // fill the current hole
      } else {
        lo = _Item.right; // the new logical hole moved one place left
      }
    }
    if (lo == hi || hi == null) {
      spec.fail(
        site,
        'sort_permutation',
        'A step loses or duplicates an occurrence. Preserve both items, including on ties.',
      );
    }
    final swapped = lo == _Item.right;
    if (stopped && (swapped || sign > 0) ||
        sign != 0 && swapped != (sign > 0)) {
      spec.fail(
        site,
        'sort_order',
        'For a pair with requested order sign $sign, '
            '${sign > 0 ? "move the right item left and continue" : "keep the pair in order"}.',
      );
    }
    if (spec.stable && swapped && sign == 0) {
      spec.fail(
        site,
        'sort_stability',
        'Equal keys would exchange their input positions. Use a strict comparison.',
      );
    }
  }

  void _execute(Statement s) {
    if (s is Block) {
      final keys = order.env.keys.toSet();
      for (final statement in s.statements) {
        if (stopped) break;
        _execute(statement);
      }
      order.env.removeWhere((k, _) => !keys.contains(k));
    } else if (s is IfStatement && s.caseClause == null) {
      final branch = order.test(s.expression)
          ? s.thenStatement
          : s.elseStatement;
      if (branch != null) _execute(branch);
    } else if (s is BreakStatement && s.label == null) {
      stopped = true;
    } else if (_local(s, mutable: true) case final v?) {
      spec.fresh(v, v.name.lexeme, [scope.list, ...scope.bindings.keys]);
      order.bind(v);
    } else if (s case ExpressionStatement(expression: AssignmentExpression e)
        when e.operator.lexeme == '=') {
      final dest = _isLeft(scope.slot(e.leftHandSide));
      final value = order.eval(e.rightHandSide);
      if (value is! _Item) {
        spec.fail(
          e,
          'sort_permutation',
          'Write one of the original items to the list.',
        );
      }
      if (dest) {
        lo = value;
      } else {
        hi = value;
      }
    } else {
      spec.reject(
        s,
        'Only comparisons, local snapshots and writes within the current pair are supported.',
      );
    }
  }
}
