part of 'verifier.dart';

typedef LoopEvidence = ({
  List<LoopProof> loops,
  ListStateProof? list,
  List<CallProof> calls,
});

final class LoopRoutine(
  final AnnotatedNode node,
  final String name,
  final FormalParameterList? signature,
  final FunctionBody body,
  final List<Clause> header,
  final LoopRules rules,
) {
  late final listState = usesListState(header, rules);
  bool get stateProof => rules.isNotEmpty || listState;
  bool get supportsCalls =>
      signature != null &&
      const {'int', 'bool', 'void'}.contains(result) &&
      signature!.parameters.every(
        (p) =>
            p.functionTypedSuffix == null &&
            (const {'int', 'bool'}.contains(p.type?.toSource()) ||
                loopElementType(p.type) != null),
      );

  Iterable<Clause> get pre => header.where((c) => c.kind == 'requires');
  Iterable<Clause> get post => header.where((c) => c.kind == 'ensures');

  String get result => switch (node) {
    MethodDeclaration(:final returnType) ||
    FunctionDeclaration(:final returnType) => returnType?.toSource() ?? '',
    _ => '',
  };

  _Verifier _verifier(
    LoopProgram program,
    Decisions decisions, [
    _Verifier? caller,
  ]) => _Verifier(
    node,
    name,
    result,
    rules,
    program.sources.models(node),
    decisions,
    listState,
    program,
    caller,
  );
}

/// A graph local to one entry point and one solver session. Only completed
/// independent proofs enter the cache. Imported declarations are read lazily.
final class LoopProgram(final ProofSources sources, final bool modular) {
  final _members = <AnnotatedNode, LoopRoutine>{};
  final _active = <LoopRoutine>{};
  final _proved = <LoopRoutine, LoopEvidence>{};

  LoopRoutine register(
    AnnotatedNode node,
    String name,
    FormalParameterList? parameters,
    FunctionBody body,
    List<Clause> header,
    LoopRules rules,
  ) {
    final routine = LoopRoutine(node, name, parameters, body, header, rules);
    _members[node] = routine;
    return routine;
  }

  LoopRoutine? _target(AnnotatedNode from, MethodInvocation call) {
    final node = sources.callable(from, call);
    if (node == null) return null;
    if (_members[node] case final known?) return known;
    if (node.root == sources.entry) return null;
    final (id, params, body) = switch (node) {
      FunctionDeclaration(:final name, :final functionExpression) => (
        name.lexeme,
        functionExpression.parameters,
        functionExpression.body,
      ),
      MethodDeclaration(:final name, :final parameters, :final body) => (
        name.lexeme,
        parameters,
        body,
      ),
      _ => throw StateError('Expected a callable declaration.'),
    };
    if (params == null) return null;
    final header = headerClauses(node).toList();
    if (!header.any((c) => c.kind == 'ensures')) return null;
    final pending = scanClauses(node.root as CompilationUnit);
    final rules = readLoopRules(body, pending);
    if (pending.keys.any((at) => at > body.offset && at < body.end)) {
      return null;
    }
    return register(
      node,
      '${declarationScope(node)}$id',
      params,
      body,
      header,
      rules,
    );
  }

  // Route ordinary client contracts (including forwarding wrappers) to
  // this interpreter if their call chain reaches a list or loop proof.
  // Leave the existing scalar, enum and collection interpreters alone.
  late final _clients = _findClients();
  bool usesSummaries(LoopRoutine r) => _clients.contains(r);

  Set<LoopRoutine> _findClients() {
    final all = _members.values
        .where((r) => r.node.root == sources.entry)
        .toList();
    final queue = all
        .where((r) => r.stateProof || modular && r.post.isNotEmpty)
        .toList();
    final clients = <LoopRoutine>{};
    final parents = <LoopRoutine, Set<LoopRoutine>>{};
    for (final r in all) {
      if (r.stateProof ||
          r.post.isEmpty ||
          !r.supportsCalls ||
          r.header.any((c) => c.kind != 'requires' && c.kind != 'ensures')) {
        continue;
      }
      r.body.accept(
        _Dependencies((call) {
          final target = _target(r.node, call);
          if (target == null) return;
          if (target.node.root != sources.entry) queue.add(target);
          (parents[target] ??= {}).add(r);
        }),
      );
    }
    while (queue.isNotEmpty) {
      for (final parent
          in parents[queue.removeLast()] ?? const <LoopRoutine>{}) {
        if (clients.add(parent)) queue.add(parent);
      }
    }
    return clients;
  }

  LoopEvidence verify(LoopRoutine r, Decisions decisions) {
    if (_proved[r] case final evidence?) return evidence;
    final signature = r.signature, body = r.body;
    if (signature == null ||
        body is! BlockFunctionBody && body is! ExpressionFunctionBody ||
        body.isAsynchronous ||
        body.isGenerator ||
        !const {'int', 'bool', 'void'}.contains(r.result)) {
      unsupported(
        body.offset,
        '${r.name}: use a synchronous int, bool or void function.',
      );
    }
    if (_active.length >= 24) {
      throw const Inconclusive('Too many nested proof dependencies.');
    }
    _active.add(r);
    try {
      final proof = r._verifier(this, decisions);
      final loops = proof.verify(signature, body, r.header);
      final sites = proof.calls.keys.toList()..sort();
      return _proved[r] = (
        loops: loops,
        list: r.listState
            ? ListStateProof(
                declaration: r.name,
                input: proof.subject,
                permutation: proof.preserve,
                operations: proof.operations,
              )
            : null,
        calls: [for (final at in sites) proof.calls[at]!],
      );
    } finally {
      _active.remove(r);
    }
  }
}

final class _Dependencies(final void Function(MethodInvocation) add)
    extends RecursiveAstVisitor<void> {
  @override
  void visitMethodInvocation(MethodInvocation node) {
    add(node);
    super.visitMethodInvocation(node);
  }
}

extension _Calls on _Verifier {
  // A call is a single evaluation step. Nested effects and calls from a
  // specification never reach this entry point.
  (_State, Object?) evaluate(Expression e, _State s) {
    if (e is ParenthesizedExpression) return evaluate(e.expression, s);
    if (e is MethodInvocation) return invoke(e, s);
    if (e is PrefixExpression && e.operator.lexeme == '!') {
      final (next, value) = evaluate(e.operand, s);
      return (
        next,
        boolean(value ?? reject(e, 'Expected a condition.'), e.offset).not,
      );
    }
    return (s, eval(e, s));
  }

  Map<String, Object> _bind(
    MethodInvocation call,
    LoopRoutine target,
    _State s,
  ) {
    final parameters = target.signature!.parameters;
    final remaining = {for (final p in parameters) p.name?.lexeme: p};
    final positional = parameters.where((p) => p.isPositional).iterator;
    final bindings = <String, Object>{};
    final typeParameters = switch (target.node) {
      FunctionDeclaration(:final functionExpression) =>
        functionExpression.typeParameters,
      MethodDeclaration(:final typeParameters) => typeParameters,
      _ => null,
    };
    String? generic;
    if (typeParameters != null) {
      if (typeParameters.typeParameters
          case [TypeParameter(bound: null, :final name)]
          when target.listState &&
              !const {'int', 'bool', 'String', 'List'}.contains(name.lexeme)) {
        generic = name.lexeme;
      } else {
        reject(
          call,
          'Use a non-generic helper or one list element type parameter.',
        );
      }
    }
    for (final arg in call.argumentList.arguments) {
      final id = arg is NamedArgument
          ? arg.name.lexeme
          : positional.moveNext()
          ? positional.current.name?.lexeme
          : null;
      final p = remaining.remove(id);
      if (p == null || id == null || p.isNamed != (arg is NamedArgument)) {
        reject(arg, 'Invalid argument for ${target.name}.');
      }
      final expr = arg.argumentExpression;
      final value = scalar(eval(expr, s));
      final type = p.type?.toSource();
      final element = loopElementType(p.type);
      if (!(type == 'int' && value is Linear ||
          type == 'bool' && value is Fact ||
          element != null &&
              value is _ListInput &&
              (element == value.element || element == generic) &&
              expr is SimpleIdentifier &&
              expr.name == value.id)) {
        reject(
          arg,
          'Expected $type for $id. Pass lists directly, without aliases.',
        );
      }
      bindings[id] = value;
    }
    if (remaining.isNotEmpty) {
      reject(call, 'Pass every argument to ${target.name} explicitly.');
    }
    return bindings;
  }

  (_State, Object?) invoke(MethodInvocation call, _State s) {
    tick();
    final target = program._target(node, call);
    if (target == null ||
        target.post.isEmpty ||
        s.env.containsKey(
          call.realTarget?.toSource().split('.').first ?? call.methodName.name,
        )) {
      reject(
        call,
        'Use a direct call to a visible top-level function or static method with @ensures.',
      );
    }
    if (program._active.contains(target)) {
      fail(
        call.offset,
        'recursive_call',
        'Circular proof dependency on ${target.name}.',
      );
    }
    final LoopEvidence evidence;
    try {
      evidence = program.verify(target, backend);
    } on Problem catch (error) {
      final location = program.sources.location(target.node, error.offset);
      fail(
        call.offset,
        error.code == 'recursive_call' ? error.code : 'unproved_callee',
        'Cannot prove ${target.name} at $location [${error.code}] ${error.message}',
      );
    }
    final args = _bind(call, target, s);
    final frame = target._verifier(program, backend, this)..inputs = args;
    final list = evidence.list;
    if (list != null) frame.subject = list.input;
    var state = _State(args, s.facts);
    for (final c in target.pre) {
      final claim = frame.condition(c, state);
      prove(
        s,
        claim,
        call.offset,
        'requires_failed',
        'Call to ${target.name} requires ${c.text}.',
      );
      state = state.assume(claim);
      s = s.assume(claim);
    }

    // Forget the old contents of a writable list. The implementation is
    // never run with caller arguments. Only a proved permutation transports
    // the total occurrence weight and the entry length automatically.
    if (list != null && list.operations.isNotEmpty) {
      final before = args[list.input]! as _ListInput;
      if (!listState || before.id != subject) {
        reject(
          call,
          'To call a mutating helper use one list and an explicit snapshot or permutation contract.',
        );
      }
      operations.addAll(list.operations);
      final length = list.permutation ? before.length : fresh();
      final after = _ListInput(
        subject,
        before.element,
        length,
        '@${symbols++}',
        list.permutation ? before.delta : fresh(),
      );
      if (list.permutation) memory.permutations[after.column] = before;
      state = state
          .bind(list.input, after)
          .assume(le(zero, length).and(le(length, highest)));
      s = s.bind(subject, after);
    }
    if (target.result != 'void') {
      state = symbolic(state, 'result', target.result == 'bool');
    }
    for (final c in target.post) {
      if (!frame.isPermutation(c)) {
        state = state.assume(frame.condition(c, state));
      }
    }
    final location = program.sources
        .file(node)
        .lineInfo
        .getLocation(call.offset);
    calls[call.offset] = CallProof(
      caller: name,
      callee: target.name,
      calleeUri: target.node.root == node.root
          ? null
          : program.sources.uri(target.node),
      line: location.lineNumber,
      column: location.columnNumber,
      requires: target.pre.length,
      ensures: target.post.length,
    );
    return (_State(s.env, state.facts, s.jump), state.env['result']);
  }

  // A helper labels its own input from zero even when the caller has
  // already reordered that list. Never confuse the two coordinate systems.
  Linear originalIndex(_Item x) {
    if (caller == null) return memory.origin(x);
    final before = inputs[subject]! as _ListInput;
    if (x.list == before) return x.index;
    return memory.relative(x, before);
  }
}
