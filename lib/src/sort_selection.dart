part of 'sort.dart';

extension on _Sort {
  // At the start of step k the chosen position is any minimum of
  // [pass, pass+k]. The only new candidate is pass+k+1. A scan that starts
  // at pass first compares that occurrence with itself, so either branch
  // keeps the same index and every later step is unchanged.
  String selection(_Indices pass, List<Statement> work, Statement outer) {
    final choice = _local(work.removeAt(0), mutable: true)!;
    final id = choice.name.lexeme;
    fresh(choice, id, [pass.list, ...pass.bindings.keys]);
    if (!_same(pass.value(choice.initializer!), _pass)) {
      fail(choice, 'sort_coverage', 'Start with the first unselected item.');
    }
    final loop = _Sweep.take(pass, work, _step, outer);
    final fromSelf = _same(loop.count, _n - _pass);
    final next = fromSelf ? _pass + _step : _pass + _one + _step;
    if (loop.counter == id ||
        loop.guard != null ||
        !fromSelf && !_same(loop.count, _n - _pass - _one)) {
      fail(loop.site, 'sort_coverage', 'Visit each remaining candidate once.');
    }
    final branch = loop.body.singleOrNull;
    if (branch is! IfStatement ||
        branch.caseClause != null ||
        branch.elseStatement != null) {
      reject(loop.site, 'Use a single conditional minimum index update.');
    }
    final update = _statements(branch.thenStatement).singleOrNull;
    if (update is! ExpressionStatement ||
        update.expression is! AssignmentExpression) {
      reject(branch, 'Assign the new candidate index.');
    }
    final set = update.expression as AssignmentExpression;
    if (set.operator.lexeme != '=' ||
        !_id(set.leftHandSide, id) ||
        !_same(loop.scope.value(set.rightHandSide), next)) {
      fail(
        set,
        'sort_index',
        'Store the index of the candidate just compared.',
      );
    }
    _Item read(IndexExpression e) {
      final idx = loop.scope.slot(e).index;
      if (_id(idx, id)) return _Item.left;
      if (_same(loop.scope.value(idx), next)) return _Item.right;
      fail(
        idx,
        'sort_index',
        'Compare the current minimum with the next candidate.',
      );
    }

    for (final sign in [-1, 0, 1]) {
      final order = _Order(this, descending ? -sign : sign, -1, {}, read: read);
      final replace = order.test(branch.expression);
      if (sign != 0 && replace != (sign > 0)) {
        fail(
          branch.expression,
          'sort_order',
          'Choose the earlier item in the requested order.',
        );
      }
    }
    final best = Integer.variable('selected');
    final end = _Indices(
      this,
      pass.list,
      {...pass.bindings, id: best},
      [...pass.facts, _pass - best, best - _n + _one],
    );
    // The guard can skip a self-swap only. When the indices coincide all
    // writes to either slot store the same occurrence.
    if (work.singleOrNull case IfStatement condition) {
      final test = condition.expression;
      if (condition.caseClause != null ||
          condition.elseStatement != null ||
          test is! BinaryExpression ||
          test.operator.lexeme != '!=' ||
          !(_same(end.value(test.leftOperand), best) &&
                  _same(end.value(test.rightOperand), _pass) ||
              _same(end.value(test.leftOperand), _pass) &&
                  _same(end.value(test.rightOperand), best))) {
        reject(condition, 'Only skip the swap when both positions coincide.');
      }
      work = _statements(condition.thenStatement);
    }
    for (final sign in [-1, 0, 1]) {
      final swap = _Exchange(this, end, _pass, best, null, sign);
      for (final s in work) {
        try {
          swap._execute(s);
        } on _OutsidePair catch (mismatch) {
          fail(
            mismatch.at,
            'sort_index',
            'Only the first and selected positions may participate in the swap.',
          );
        }
      }
      if (swap.stopped || swap.lo != _Item.right || swap.hi != _Item.left) {
        fail(
          work.firstOrNull ?? outer,
          'sort_permutation',
          'Swap the selected occurrence with the first unselected item.',
        );
      }
    }
    if (stable) {
      fail(
        outer,
        'stability_unproved',
        'Selection can move the first item past an equal key, even with a strict comparison.',
      );
    }
    return 'selection';
  }
}
