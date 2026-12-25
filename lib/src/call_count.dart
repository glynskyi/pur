part of 'proof.dart';

// Direct invocations on normally completing paths. A collection is represented
// by its entry length. Element values and callback return values are opaque.
const _implicitMembers = {
  'length',
  'isEmpty',
  'isNotEmpty',
  'forEach',
  'toList',
};
final _zeroCalls = Integer.number(BigInt.zero);
bool _sequenceType(String? t) =>
    t != null &&
    (t.startsWith('List<') || t.startsWith('Iterable<')) &&
    t.endsWith('>');

bool _callbackParam(FormalParameter p) =>
    p.type is GenericFunctionType &&
        (p.type! as GenericFunctionType).question == null ||
    p.functionTypedSuffix != null;

bool _finalField(AstNode? owner, String name) {
  if (owner is! ClassDeclaration) return false;
  if (owner.namePart case PrimaryConstructorDeclaration(
    :final formalParameters,
  )) {
    if (formalParameters.parameters.any(
      (p) => p.isFinal && p.name?.lexeme == name,
    )) {
      return true;
    }
  }
  return owner.body.members.whereType<FieldDeclaration>().any(
    (f) =>
        f.fields.isFinal &&
        f.fields.variables.any((v) => v.name.lexeme == name),
  );
}

extension CallCountProof on Proof {
  void checkCalls(
    FormalParameterList? parameters,
    FunctionBody body,
    List<Clause> conditions,
    Clause c,
    Map<String, String> imports,
    String scope,
  ) {
    final rule = parseContractExpression(c.text);
    if (rule is! BinaryExpression || rule.leftOperand is! MethodInvocation) {
      unsupported(
        c.offset,
        'Use calls(callback) == length or calls(repo.save) <= 1.',
      );
    }
    final calls = rule.leftOperand as MethodInvocation;
    final target = calls.argumentList.arguments.singleOrNull;
    if (calls.methodName.name != 'calls' ||
        calls.realTarget != null ||
        calls.typeArguments != null ||
        target is! Identifier ||
        target is! SimpleIdentifier && target is! PrefixedIdentifier ||
        body.isGenerator ||
        parameters == null) {
      unsupported(
        c.offset,
        'Expected one callback parameter or receiver.method.',
      );
    }
    final receiver = target is PrefixedIdentifier ? target.prefix.name : null;
    final key = target is PrefixedIdentifier
        ? target.identifier.name
        : target.name;
    final root = receiver ?? key;
    final inputs = parameters.parameters;
    final param = inputs.where((p) => p.name?.lexeme == root).singleOrNull;
    final owner = node.parent?.parent;
    if (root == '_' ||
        (receiver == null
            ? param == null || !_callbackParam(param)
            : param == null && !_finalField(owner, root))) {
      unsupported(
        c.offset,
        '$name: $root must be a callback parameter or a known receiver.',
      );
    }
    final sizes = <String, Object>{};
    final replay = ReplayTypes();
    final knownTypes =
        (owner is! ExtensionDeclaration || replay.bind(owner.typeParameters)) &&
        replay.bind(switch (node) {
          FunctionDeclaration(:final functionExpression) =>
            functionExpression.typeParameters,
          MethodDeclaration(:final typeParameters) => typeParameters,
          _ => null,
        });
    final canReplay = <String>{};
    final facts = <Integer>[];
    final flags = <String>[];
    void addSize(String id, String type) {
      if (knownTypes && replay.sequence(type)) {
        canReplay.add(id);
      }
      final length = Integer.variable('$id.length');
      sizes[id] = length;
      facts.addAll([-length, length - _max]);
    }

    if (owner is ExtensionDeclaration &&
        node is MethodDeclaration &&
        !(node as MethodDeclaration).isStatic &&
        _sequenceType(owner.onClause?.extendedType.toSource())) {
      addSize('this', owner.onClause!.extendedType.toSource());
    }
    for (final p in inputs) {
      final id = p.name?.lexeme;
      if (id == null ||
          id == '_' ||
          _implicitMembers.contains(id) && sizes.containsKey('this')) {
        unsupported(p.offset, 'Use named, unambiguous parameters.');
      }
      if (p.functionTypedSuffix != null) continue;
      if (_sequenceType(p.type?.toSource())) addSize(id, p.type!.toSource());
      if (p.type?.toSource() == 'bool') flags.add(id);
    }
    if (flags.length > 8 || sizes.length > 16) {
      throw const Inconclusive('Too many inputs to count calls.');
    }
    final frame = _CallFrame(this, receiver, key, imports);
    var paths = [_Path(sizes, facts, _context.decisions)];
    for (final flag in flags) {
      paths = [
        for (final p in paths) ...[p.bind(flag, false), p.bind(flag, true)],
      ];
    }
    for (final condition in conditions) {
      final expr = parseContractExpression(condition.text);
      if (expr == null) {
        unsupported(condition.offset, 'Expected a size or flag condition.');
      }
      paths = [
        for (final p in paths)
          for (final (q, yes) in frame.guard(expr, p, condition.offset))
            if (yes) q,
      ];
      if (paths.isEmpty) {
        throw Problem(
          condition.offset,
          'impossible_requires',
          '$name: no input satisfies all preconditions.',
        );
      }
    }
    final op = rule.operator.lexeme;
    for (final input in paths) {
      final rhs = frame.bound(rule.rightOperand, input, c.offset);
      for (final result in frame.run(body, input)) {
        for (final (bad, ok) in _compare(
          result.path,
          result.calls - rhs,
          op,
          c.offset,
        )) {
          if (ok) continue;
          final model = bad.decisions.decide(bad.facts)!;
          final actual = result.calls.evaluate(model);
          final expected = rhs.evaluate(model);
          final args = <String, Object>{};
          final details = <String>[];
          for (final entry in input.env.entries) {
            final id = entry.key;
            final value = entry.value;
            if (value is Integer) {
              final n = value.evaluate(model);
              details.add('$id.length=$n');
              if (canReplay.contains(id) && n <= BigInt.from(128)) {
                args[id] = List<int>.unmodifiable(
                  List<int>.filled(n.toInt(), 42),
                );
              }
            } else {
              details.add('$id=$value');
              args[id] = value;
            }
          }
          final concrete =
              receiver == null &&
              args.length == input.env.length &&
              inputs.every(
                (p) => p == param || args.containsKey(p.name?.lexeme),
              ) &&
              actual <= _max.constant &&
              expected <= _max.constant;
          throw Problem(
            c.offset,
            'call_count_failed',
            '$scope$name: calls(${target.name})=$actual, expected $op $expected'
                '${details.isEmpty ? "" : " for ${details.join(', ')}"}.',
            concrete
                ? Counterexample(
                    declaration: '$scope$name',
                    inputs: args,
                    actual: actual.toInt(),
                    expected: expected.toInt(),
                    callback: key,
                    relation: op,
                  )
                : null,
          );
        }
      }
    }
  }
}

final class _Flow(
  final _Path path,
  final Integer calls, {
  final bool returned = false,
}) {
  _Flow add(Integer cost) => _Flow(path, calls + cost);
  _Flow at(_Path p) => _Flow(p, calls, returned: returned);
}

final class _CallFrame(
  final Proof proof,
  final String? receiver,
  final String key,
  final Map<String, String>? imports,
) {
  String get root => receiver ?? key;
  Never reject(AstNode n) => unsupported(
    imports == null ? proof.node.offset : n.offset,
    '${proof.name}: cannot bound calls to $root here. Use direct calls, stable inputs and explicit branches.',
  );

  Integer? size(Expression? e, _Path p) {
    final id = switch (e) {
      SimpleIdentifier() => e.name,
      ThisExpression() || null => 'this',
      _ => null,
    };
    final v = p.env[id];
    return v is Integer ? v : null;
  }

  (Integer?, String) _property(Expression e, _Path p) => switch (e) {
    PrefixedIdentifier() => (size(e.prefix, p), e.identifier.name),
    PropertyAccess(target: ThisExpression()) => (
      size(e.target, p),
      e.propertyName.name,
    ),
    SimpleIdentifier() => (size(null, p), e.name),
    _ => (null, ''),
  };

  Integer bound(Expression e, _Path p, int offset) {
    final n = _number(e);
    if (n != null && n >= BigInt.zero && n <= _max.constant) {
      return Integer.number(n);
    }
    if (_property(e, p) case (final length?, 'length')) return length;
    unsupported(offset, 'Use a nonnegative literal or an input length.');
  }

  Iterable<(_Path, bool)> guard(Expression e, _Path p, int offset) sync* {
    if (--proof._context.budget < 0) {
      throw const Inconclusive('Too many call-count paths.');
    }
    if (e is ParenthesizedExpression) {
      yield* guard(e.expression, p, offset);
    } else if (e is SimpleIdentifier && p.env[e.name] is bool) {
      yield (p, p.env[e.name]! as bool);
    } else if (e is PrefixExpression && e.operator.lexeme == '!') {
      for (final (q, b) in guard(e.operand, p, offset)) {
        yield (q, !b);
      }
    } else if (e is BinaryExpression) {
      final op = e.operator.lexeme;
      if (op == '&&' || op == '||') {
        for (final (q, b) in guard(e.leftOperand, p, offset)) {
          if (b == (op == '||')) {
            yield (q, b);
          } else {
            yield* guard(e.rightOperand, q, offset);
          }
        }
      } else {
        yield* proof._compare(
          p,
          bound(e.leftOperand, p, offset) - bound(e.rightOperand, p, offset),
          op,
          offset,
        );
      }
    } else if (_property(e, p) case (final length?, final prop)
        when prop == 'isEmpty' || prop == 'isNotEmpty') {
      yield* proof._compare(p, length, prop == 'isEmpty' ? '==' : '!=', offset);
    } else {
      unsupported(
        offset,
        'Use a size comparison, emptiness check or boolean parameter.',
      );
    }
  }

  Iterable<_Flow> run(FunctionBody body, _Path path) {
    final start = _Flow(path, _zeroCalls);
    return switch (body) {
      BlockFunctionBody() => _step(body.block, start),
      ExpressionFunctionBody() => _expr(body.expression, start),
      _ => reject(body),
    };
  }

  Iterable<_Flow> _step(Statement s, _Flow f) sync* {
    if (--proof._context.budget < 0) {
      throw const Inconclusive('Too many call-count paths.');
    }
    final p = f.path;
    switch (s) {
      case Block():
        var states = [f];
        for (final child in s.statements) {
          states = [
            for (final state in states)
              if (state.returned) state else ..._step(child, state),
          ];
        }
        for (final state in states) {
          yield state.at(_Path(p.env, state.path.facts, p.decisions));
        }
      case IfStatement(caseClause: null):
        for (final (q, yes) in guard(
          s.expression,
          p,
          imports == null ? proof.node.offset : s.offset,
        )) {
          final branch = yes ? s.thenStatement : s.elseStatement;
          if (branch == null) {
            yield f.at(q);
          } else {
            yield* _step(branch, f.at(q));
          }
        }
      case ReturnStatement(:final expression):
        for (final next
            in expression == null
                ? [f]
                : _expr(expression, f, returning: true)) {
          yield _Flow(next.path, next.calls, returned: true);
        }
      case ExpressionStatement(:final expression):
        yield* _expr(expression, f);
      case VariableDeclarationStatement(:final variables)
          when !variables.isLate:
        final v = variables.variables.singleOrNull;
        final e = v?.initializer;
        if (v == null ||
            e == null ||
            v.name.lexeme == root ||
            p.env.containsKey(v.name.lexeme)) {
          reject(s);
        }
        final id = v.name.lexeme;
        if (p.env.containsKey('this') && _implicitMembers.contains(id)) {
          reject(s);
        }
        if (e is MethodInvocation &&
            e.methodName.name == 'toList' &&
            !e.isCascaded &&
            !e.isNullAware &&
            size(e.target, p) != null) {
          if (!variables.isFinal) reject(s);
          _audit(e.argumentList, p);
          yield f.at(p.bind(id, size(e.target, p)!));
        } else if (size(e, p) case final n?) {
          if (!variables.isFinal) reject(s);
          yield f.at(p.bind(id, n));
        } else {
          for (final next in _expr(e, f)) {
            yield next.at(next.path.bind(id, v));
          }
        }
      case ForStatement(
        awaitKeyword: null,
        forLoopParts: ForEachPartsWithDeclaration parts,
      ):
        yield* _repeat(parts, s.body, f);
      case ForStatement(awaitKeyword: null, forLoopParts: ForParts()):
        // A data-only loop may permute a copy by index but cannot change
        // its length, exit the enclosing function or touch the callback.
        _audit(s, p);
        yield f;
      default:
        reject(s);
    }
  }

  Iterable<_Flow> _repeat(
    ForEachPartsWithDeclaration parts,
    AstNode body,
    _Flow f,
  ) sync* {
    final n = size(parts.iterable, f.path);
    final id = parts.loopVariable.name.lexeme;
    if (n == null ||
        id == root ||
        f.path.env.containsKey(id) ||
        f.path.env.containsKey('this') && _implicitMembers.contains(id)) {
      reject(parts);
    }
    final start = _Flow(f.path.bind(id, parts.loopVariable), _zeroCalls);
    final states = switch (body) {
      Statement() => _step(body, start),
      Expression() => _expr(body, start),
      _ => reject(body),
    };
    for (final step in states) {
      if (step.returned || !step.calls.isConstant) reject(body);
      yield _Flow(
        _Path(f.path.env, step.path.facts, f.path.decisions),
        f.calls + n * step.calls,
      );
    }
  }

  Iterable<_Flow> _expr(Expression e, _Flow f, {bool returning = false}) sync* {
    final p = f.path;
    if (e is AwaitExpression || e is ParenthesizedExpression) {
      yield* _expr(
        e is AwaitExpression
            ? e.expression
            : (e as ParenthesizedExpression).expression,
        f,
        returning: returning,
      );
      return;
    }
    if (returning && size(e, p) != null) {
      yield f;
      return;
    }
    if (e case ListLiteral(
      elements: [
        ForElement(
          awaitKeyword: null,
          forLoopParts: ForEachPartsWithDeclaration parts,
          :final body,
        ),
      ],
    )) {
      yield* _repeat(parts, body, f);
      return;
    }
    if (e is MethodInvocation && !e.isCascaded && !e.isNullAware) {
      final method = e.methodName.name;
      final args = e.argumentList.arguments;
      if (receiver == null
          ? e.target == null && method == key ||
                _id(e.target, key) && method == 'call'
          : _id(e.target, receiver!) && method == key) {
        _audit(e.argumentList, p);
        yield f.add(Integer.one);
        return;
      }
      if (receiver == null &&
          args.any((a) => a is SimpleIdentifier && a.name == key)) {
        if (method == 'forEach' &&
            args.length == 1 &&
            size(e.target, p) != null) {
          yield f.add(size(e.target, p)!);
        } else {
          yield* _forward(e, f);
        }
        return;
      }
    }
    _audit(e, p);
    yield f;
  }

  // A single unprefixed top-level helper, resolved by declaration. Map
  // positional arguments into its own frame, and return to the caller.
  Iterable<_Flow> _forward(MethodInvocation call, _Flow f) sync* {
    final name = call.methodName.name;
    final unit = proof.node.root as CompilationUnit;
    final owner = proof.node.parent?.parent;
    final inputs = switch (proof.node) {
      FunctionDeclaration(:final functionExpression) =>
        functionExpression.parameters,
      MethodDeclaration(:final parameters) => parameters,
      _ => null,
    };
    if (proof.node is MethodDeclaration &&
            (owner is! ExtensionDeclaration ||
                owner.body.members.whereType<MethodDeclaration>().any(
                  (m) => m.name.lexeme == name,
                )) ||
        inputs!.parameters.any((p) => p.name?.lexeme == name) ||
        imports == null ||
        call.target != null ||
        name == proof.name ||
        f.path.env.containsKey(name)) {
      reject(call);
    }
    final definitions = <FunctionDeclaration>[];
    void collect(CompilationUnit u) {
      definitions.addAll(
        u.declarations.whereType<FunctionDeclaration>().where(
          (d) => d.name.lexeme == name,
        ),
      );
    }

    collect(unit);
    for (final d in directImports(unit)) {
      final text = imports![d.uri.stringValue];
      if (text == null || name.startsWith('_')) continue;
      final parsed = parseString(content: text, throwIfDiagnostics: false);
      if (parsed.errors.isNotEmpty) reject(call);
      collect(parsed.unit);
    }
    final helper = definitions.singleOrNull?.functionExpression;
    if (helper == null ||
        helper.body.isAsynchronous ||
        helper.body.isGenerator ||
        helper.parameters == null) {
      reject(call);
    }
    final params = helper.parameters!.parameters
        .where((p) => p.isPositional)
        .toList();
    final args = call.argumentList.arguments;
    if (args.length != params.length) reject(call);
    final bindings = <String, Object>{};
    String? callback;
    for (var i = 0; i < args.length; i++) {
      final arg = args[i], param = params[i];
      final id = param.name?.lexeme;
      if (id == null || id == '_' || arg is! Expression) reject(call);
      if (_id(arg, key) && _callbackParam(param) && callback == null) {
        callback = id;
      } else if (size(arg, f.path) != null &&
          _sequenceType(param.type?.toSource())) {
        bindings[id] = size(arg, f.path)!;
      } else {
        reject(call);
      }
    }
    if (callback == null) reject(call);
    final frame = _CallFrame(proof, null, callback, null);
    final p = f.path;
    try {
      for (final step in frame.run(
        helper.body,
        _Path(bindings, p.facts, p.decisions),
      )) {
        yield _Flow(
          _Path(p.env, step.path.facts, p.decisions),
          f.calls + step.calls,
        );
      }
    } on Problem catch (error) {
      throw Problem(
        call.offset,
        error.code,
        'While checking $name: ${error.message}',
      );
    }
  }

  // Ignore unrelated computation only after checking the whole subtree.
  // Never infer zero calls just because a statement shape is unfamiliar.
  void _audit(AstNode n, _Path p) {
    if (n is BreakStatement ||
        n is ContinueStatement ||
        n is ReturnStatement ||
        n is ThrowExpression ||
        n is RethrowExpression ||
        n is YieldStatement ||
        n is ThisExpression ||
        n is PatternAssignment ||
        n is FunctionDeclarationStatement) {
      reject(n);
    }
    if (n is SimpleIdentifier) {
      final parent = n.parent;
      if (n.name == root) {
        if (receiver == null ||
            parent is! MethodInvocation ||
            parent.target != n ||
            parent.methodName.name == key) {
          reject(n);
        }
      }
      if (p.env[n.name] is Integer) {
        final read =
            parent is PrefixedIdentifier &&
            parent.prefix == n &&
            const {
              'first',
              'last',
              'length',
              'isEmpty',
              'isNotEmpty',
            }.contains(parent.identifier.name) &&
            !parent.identifier.inSetterContext();
        if (!read && !(parent is IndexExpression && parent.target == n)) {
          reject(n);
        }
      }
      if (p.env.containsKey('this') &&
          (n.name == 'length' && n.inSetterContext() ||
              parent is MethodInvocation &&
                  parent.target == null &&
                  parent.methodName == n)) {
        reject(n);
      }
    }
    if (n is AssignmentExpression &&
        p.env.containsKey(n.leftHandSide.toSource())) {
      reject(n);
    }
    for (final child in n.childEntities.whereType<AstNode>()) {
      _audit(child, p);
    }
  }
}
