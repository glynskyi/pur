part of 'sequence.dart';

// Each linked procedure has a checked local sequence. Expansion uses those
// clauses as summaries, retaining argument identities and fresh result slots.
// It does not interpret Dart expressions or run application code.
typedef _Procedure = ({
  AnnotatedNode node,
  String name,
  String result,
  FormalParameterList parameters,
  FunctionBody body,
});

_Procedure _procedure(AnnotatedNode node) {
  final (id, type, parameters, body) = switch (node) {
    FunctionDeclaration(
      :final name,
      :final returnType,
      :final functionExpression,
    ) =>
      (
        name.lexeme,
        returnType,
        functionExpression.parameters,
        functionExpression.body,
      ),
    MethodDeclaration(
      :final name,
      :final returnType,
      :final parameters,
      :final body,
    ) =>
      (name.lexeme, returnType, parameters, body),
    _ => unsupported(node.offset, 'Expected a procedure.'),
  };
  if (type is! NamedType ||
      type.name.lexeme != 'Future' ||
      type.importPrefix != null ||
      type.question != null ||
      type.typeArguments?.arguments.length != 1 ||
      parameters == null ||
      parameters.parameters.any(
        (p) =>
            p.name == null ||
            p.type == null ||
            p.isOptional ||
            p.name!.lexeme == '_',
      )) {
    unsupported(
      node.offset,
      'Use Future<T> with explicit, required parameters for expanded sequences.',
    );
  }
  return (
    node: node,
    name: '${declarationScope(node)}$id',
    result: type.typeArguments!.arguments.single.toSource(),
    parameters: parameters,
    body: body,
  );
}

Iterable<Clause> _sequences(AnnotatedNode node) =>
    headerClauses(node).where((c) => c.kind == 'sequence');

MethodDeclaration? _member(ClassDeclaration owner, String name) => owner
    .body
    .members
    .whereType<MethodDeclaration>()
    .where((d) => !d.isStatic && d.name.lexeme == name)
    .singleOrNull;

Never _dependency(
  ProofSources files,
  AnnotatedNode target,
  int site,
  Problem problem,
) {
  throw Problem(
    site,
    problem.code == 'recursive_call' ? problem.code : 'unproved_callee',
    '${files.location(target, problem.offset)} [${problem.code}] ${problem.message}',
  );
}

MethodDeclaration _implementation(
  MethodDeclaration method,
  Clause clause,
  ProofSources files,
) {
  Never invalid(String reason) => throw Problem(
    clause.offset,
    'invalid_binding',
    '${method.name.lexeme}: $reason',
  );
  final binding = sequenceBinding(clause);
  final owner = method.parent?.parent;
  if (binding == null ||
      owner is! ClassDeclaration ||
      method.isStatic ||
      method.body is! EmptyFunctionBody ||
      _sequences(method).length != 1) {
    invalid(
      "Use @sequence from Implementation in 'file.dart' on one abstract method.",
    );
  }
  final (name, ref) = binding;
  final unit = files.load(method, ref);
  final impl = unit?.declarations
      .whereType<ClassDeclaration>()
      .where((d) => d.namePart.typeName.lexeme == name)
      .singleOrNull;
  final base = owner.namePart.typeName.lexeme;
  if (impl == null ||
      name.startsWith('_') ||
      method.name.lexeme.startsWith('_') ||
      files.lookup(impl, base) != owner ||
      !(impl.extendsClause?.superclass.toSource() == base ||
          (impl.implementsClause?.interfaces.any((i) => i.toSource() == base) ??
              false))) {
    invalid(
      'Expected $name in $ref to directly extend or implement $base from this library.',
    );
  }
  final target = _member(impl, method.name.lexeme);
  if (target == null || target.body is EmptyFunctionBody) {
    invalid('Missing concrete method on $name.');
  }
  final signature = _procedure(method);
  final declared = signature.parameters.parameters;
  try {
    final concrete = _procedure(target);
    final actual = concrete.parameters.parameters;
    if (signature.result != concrete.result ||
        declared.length != actual.length ||
        declared.indexed.any((pair) {
          final (i, p) = pair;
          final a = actual[i];
          return p.type!.toSource() != a.type!.toSource() ||
              p.isNamed != a.isNamed ||
              p.isNamed && p.name!.lexeme != a.name!.lexeme;
        })) {
      throw Problem(
        target.offset,
        'invalid_binding',
        'Signature of $name.${method.name.lexeme} differs from $base.',
      );
    }
  } on Problem catch (error) {
    _dependency(files, target, clause.offset, error);
  }
  return target;
}

void checkBinding(AnnotatedNode node, Clause clause, ProofSources files) {
  if (node is! MethodDeclaration) {
    throw Problem(
      clause.offset,
      'invalid_binding',
      'Expected an abstract interface method.',
    );
  }
  final target = _implementation(node, clause, files);
  try {
    _Expansion(files).visit(_procedure(target), {}, forwarding: true);
  } on Problem catch (error) {
    _dependency(files, target, clause.offset, error);
  }
}

SequenceProof checkExpanded(
  AnnotatedNode node,
  Clause clause,
  ProofSources files,
) {
  final proof = _Expansion(files);
  final root = _procedure(node);
  proof.visit(root, {});
  return SequenceProof(
    declaration: root.name,
    calls: proof.calls,
    steps: _parseSteps(
      clause.text.substring('expanded '.length),
      clause.offset,
    ).map((s) => s.source),
  );
}

// A scope maps formal references to arguments in the outermost declaration.
// Result labels are alpha-renamed across files and separate invocations.
final class _Scope(
  final Map<String, String> names,
  int start, {
  final bool nested = false,
}) {
  final locals = <String>{};
  int next = start;
  String id(String name, int at, {bool endpoint = false}) {
    final value = names[name];
    if (value != null) return value;
    if (locals.contains(name) || nested && !endpoint && name != '_') {
      unsupported(
        at,
        'Bind "$name" to a parameter or a captured result before forwarding it.',
      );
    }
    return name;
  }

  String event(_Step step, int at) {
    final expr = step.pattern;
    if (expr is! MethodInvocation || step.returned) {
      unsupported(at, 'Write each expanded step as a call with its arguments.');
    }
    final label = step.capture;
    final text =
        '${step.awaited ? "await " : ""}${term(expr, at, endpoint: true)}';
    if (label == null) return text;
    final slot = '#${next++}';
    capture(label, slot, at);
    return '$slot = $text';
  }

  void capture(String label, String slot, int at) {
    if (names.containsKey(label)) {
      unsupported(at, 'Use a fresh name for each captured result.');
    }
    names[label] = slot;
  }

  String term(Expression raw, int at, {bool endpoint = false}) {
    final e = _unwrap(raw);
    String value(Expression child) => term(child, at);
    if (e is SimpleIdentifier) return id(e.name, at, endpoint: endpoint);
    if (_property(e) case (final field, final receiver)) {
      return '${term(receiver, at, endpoint: endpoint)}.$field';
    }
    if (e is MethodInvocation) {
      final receiver = e.target;
      // An unqualified constructor in an options object is a call name.
      // Its arguments still have to resolve in this frame, including
      // arguments nested several constructors deep.
      final target = receiver == null
          ? id(
              e.methodName.name,
              at,
              endpoint:
                  endpoint || _constructorName.hasMatch(e.methodName.name),
            )
          : '${term(receiver, at, endpoint: endpoint)}.${e.methodName.name}';
      if (target.startsWith('#')) {
        unsupported(at, 'Pass captured results as call arguments.');
      }
      final positional = <String>[], named = <String>[];
      for (final a in e.argumentList.arguments) {
        final v = value(a.argumentExpression);
        if (a is NamedArgument) {
          named.add('${a.name.lexeme}: $v');
        } else {
          positional.add(v);
        }
      }
      named.sort();
      return '$target(${[...positional, ...named].join(", ")})';
    }
    if (e is IntegerLiteral ||
        e is NullLiteral ||
        e is BooleanLiteral ||
        e is SimpleStringLiteral ||
        e is DotShorthandPropertyAccess) {
      return e.toSource();
    }
    unsupported(
      at,
      'Use names, field reads, literals and direct calls in expanded patterns.',
    );
  }

  Map<String, String> bind(_Procedure callee, MethodInvocation call, int at) {
    final params = callee.parameters.parameters;
    final positional = params.where((p) => !p.isNamed).iterator;
    final available = {for (final p in params) p.name!.lexeme: p};
    final bindings = <String, String>{};
    for (final a in call.argumentList.arguments) {
      final key = a is NamedArgument
          ? a.name.lexeme
          : positional.moveNext()
          ? positional.current.name!.lexeme
          : null;
      final p = available.remove(key);
      final arg = _unwrap(a.argumentExpression);
      if (key == null ||
          p == null ||
          p.isNamed != (a is NamedArgument) ||
          !(arg is SimpleIdentifier && arg.name != '_' ||
              arg is PrefixedIdentifier &&
                  arg.prefix.name != '_' &&
                  arg.identifier.name != '_')) {
        unsupported(
          at,
          'Forward explicit named or positional references to ${callee.name}.',
        );
      }
      bindings[key] = term(arg, at);
    }
    if (available.isNotEmpty) {
      unsupported(at, 'Supply all arguments to ${callee.name}.');
    }
    return bindings;
  }
}

final class _Expansion(
  final ProofSources files, [
  Set<AnnotatedNode>? checked,
]) {
  // A repeated argument must not make an invalid intermediate specification
  // true by accident. Check each expanded child in its own scope as well.
  final independent = checked ?? <AnnotatedNode>{};
  final active = <AnnotatedNode>{};
  final calls = <SequenceLink>[];
  final events = <String>[];
  int slots = 0;

  final route = <SequenceLink>[];
  final operations = <_Operation>[];
  // Captured/forwarded values refer back to a particular invocation, even
  // if another invocation has the same spelling or the same local name.
  final origins = <String, int>{};
  final validations = <_Validation>[];

  // A non-void callee returns the slot of an actual awaited operation.
  // Never synthesize a value from the written return type.
  String? visit(
    _Procedure proc,
    Map<String, String> args, {
    bool forwarding = false,
  }) {
    final node = proc.node;
    if (!active.add(node)) {
      throw Problem(
        node.offset,
        'recursive_call',
        'Circular sequence through ${proc.name}.',
      );
    }
    if (active.length > 24 || calls.length > 256 || events.length > 512) {
      unsupported(node.offset, 'Split this workflow into smaller sequences.');
    }
    final rules = _sequences(node);
    final local = rules
        .where((c) => !c.text.startsWith('expanded '))
        .singleOrNull;
    final expanded = rules
        .where((c) => c.text.startsWith('expanded '))
        .toList();
    final body = proc.body;
    if (local == null ||
        expanded.length > 1 ||
        body is! BlockFunctionBody ||
        !body.isAsynchronous ||
        body.isGenerator) {
      unsupported(
        node.offset,
        '${proc.name} needs one local @sequence on a straight-line async body.',
      );
    }
    final sequence = Sequence(proc.name, local);
    sequence.check(body);
    final statements = _normalStatements(
      body,
      sequence,
      forwarding: forwarding,
    );
    final inputs = {
      for (final p in proc.parameters.parameters)
        p.name!.lexeme: p.name!.lexeme,
      ...args,
    };
    final scope = _Scope({...inputs}, slots, nested: active.length > 1);
    final start = events.length, prior = calls.length, firstSlot = slots;
    final locals = scope.locals;
    final frame = _ReplyFrame();
    Never unaccounted() => unsupported(
      body.offset,
      '${proc.name}: account for every statement in the local sequence.',
    );
    String? result;
    var cursor = 0;
    for (final stmt in statements) {
      if (frame.accepts(stmt)) {
        validations.add((
          statement: stmt,
          before: operations.length,
          frame: frame,
        ));
        if (stmt is VariableDeclarationStatement) {
          final name = stmt.variables.variables.single.name.lexeme;
          if (scope.names.containsKey(name) || !locals.add(name)) {
            unsupported(stmt.offset, 'Use distinct result names.');
          }
        }
        continue;
      }
      if (cursor >= sequence.steps.length) unaccounted();
      final i = cursor++, step = sequence.steps[i];
      if (step.returned != (stmt is ReturnStatement) ||
          step.returned &&
              (proc.result == 'void' || i != sequence.steps.length - 1)) {
        unsupported(
          stmt.offset,
          'Match the final return explicitly in the sequence.',
        );
      }
      if (step.valueLabel case final label?) {
        // Sequence.check has established identity with the original local.
        result = scope.names[label];
        if (!step.returned || result == null || !result.startsWith('#')) {
          unsupported(
            stmt.offset,
            'Return a result captured in this sequence.',
          );
        }
        continue;
      }
      final pattern = step.pattern;
      if (pattern is! MethodInvocation) {
        unsupported(local.offset, 'Give each sequence step its arguments.');
      }
      final expression = switch (stmt) {
        ReturnStatement(:final expression) => expression,
        ExpressionStatement(:final expression) when step.capture == null =>
          expression,
        VariableDeclarationStatement(:final variables)
            when variables.variables.length == 1 &&
                _immutable(variables.variables.single) &&
                (step.capture != null || step.awaited) =>
          variables.variables.single.initializer,
        _ => null,
      };
      if (expression == null) {
        unsupported(
          stmt.offset,
          'Use a direct call or capture its result in a final local.',
        );
      }
      final outer = _unwrap(expression);
      final actual = outer is AwaitExpression
          ? _unwrap(outer.expression)
          : outer;
      if (actual is! MethodInvocation ||
          actual.typeArguments != null ||
          _name(actual) != step.target ||
          locals.contains(step.target.split('.').first)) {
        unsupported(stmt.offset, 'Expected a direct call to ${step.target}.');
      }
      final variable = stmt is VariableDeclarationStatement
          ? stmt.variables.variables.single
          : null;
      if (variable != null) {
        final name = variable.name.lexeme;
        if (name == '_' || scope.names.containsKey(name) || !locals.add(name)) {
          unsupported(stmt.offset, 'Use distinct result names.');
        }
      }
      final target = _resolveCall(proc, actual);
      if (target == null) {
        scope.next = slots;
        final targetName = pattern.realTarget?.toSource();
        if (targetName != null && !_identifier.hasMatch(targetName)) {
          unsupported(actual.offset, 'Use a direct operation receiver.');
        }
        final name = scope
            .term(pattern, local.offset, endpoint: true)
            .split('(')
            .first;
        final index = operations.length;
        operations.add((
          name: name,
          invocation: actual,
          awaited: step.awaited,
          route: List<SequenceLink>.of(route),
        ));
        if (step.returned && !step.awaited) {
          if (forwarding || expanded.isNotEmpty) {
            unsupported(
              stmt.offset,
              'Forward an awaited value without wrapping it.',
            );
          }
          // A root may map a successful reply to a Result variant.
          result = '#return';
        } else if (step.returned) {
          final slot = '#${scope.next++}';
          events.add(
            '$slot = await ${scope.term(pattern, local.offset, endpoint: true)}',
          );
          result = slot;
          origins[slot] = index;
        } else {
          events.add(scope.event(step, local.offset));
          if (variable != null && step.awaited) {
            frame.replies[variable] = index;
            if (step.capture case final label?) {
              origins[scope.names[label]!] = index;
            }
          }
        }
        slots = scope.next;
        continue;
      }
      if (!step.awaited) {
        throw Problem(
          actual.offset,
          'sequence_failed',
          'Directly await ${step.target} before continuing.',
        );
      }
      final (callee, via) = target;
      try {
        final child = _procedure(callee);
        final bindings = scope.bind(child, pattern, callee.offset);
        calls.add(
          SequenceLink(
            caller: proc.name,
            callerUri: files.uri(node),
            line: files
                .file(node)
                .lineInfo
                .getLocation(actual.offset)
                .lineNumber,
            callee: child.name,
            calleeUri: files.uri(callee),
            via: via,
          ),
        );
        route.add(calls.last);
        final returned = visit(child, bindings, forwarding: true);
        route.removeLast();
        if (step.returned || variable != null) {
          if (returned == null) {
            unsupported(
              callee.offset,
              'Expected a forwarded value from ${child.name}.',
            );
          }
          if (step.returned) {
            result = returned;
          } else {
            if (origins[returned] case final index?) {
              frame.replies[variable!] = index;
            }
            if (step.capture case final label?) {
              scope.capture(label, returned, stmt.offset);
            }
          }
        } else if (returned != null) {
          unsupported(
            callee.offset,
            'Use the returned value of ${child.name}.',
          );
        }
      } on Problem catch (error) {
        _dependency(files, callee, actual.offset, error);
      }
    }
    if (cursor != sequence.steps.length) unaccounted();
    if (proc.result != 'void' && result == null) {
      unsupported(
        node.offset,
        'Account for the returned value of ${proc.name}.',
      );
    }
    if (expanded case [final spec]) {
      if (active.length > 1 && independent.add(node)) {
        _Expansion(files, independent).visit(proc, {});
      }
      if (calls.length == prior) {
        throw Problem(
          spec.offset,
          'unproved_callee',
          '${proc.name}: no linked sequence. Check imports, contracts and interface bindings.',
        );
      }
      final expected = _parseSteps(
        spec.text.substring('expanded '.length),
        spec.offset,
      );
      final view = _Scope(inputs, firstSlot, nested: active.length > 1);
      for (var i = 0; i < expected.length || start + i < events.length; i++) {
        final want = i < expected.length
            ? view.event(expected[i], spec.offset)
            : null;
        final got = start + i < events.length ? events[start + i] : null;
        if (want != got) {
          throw Problem(
            spec.offset,
            'sequence_mismatch',
            '${proc.name}: step ${i + 1} expected ${want ?? "end"}, found ${got ?? "end"}.',
          );
        }
      }
    }
    active.remove(node);
    return result;
  }

  (AnnotatedNode, String?)? _resolveCall(
    _Procedure proc,
    MethodInvocation call,
  ) {
    final node = proc.node;
    final owner = node.parent?.parent;
    final receiver = call.realTarget;
    final parameters = proc.parameters.parameters;
    TypeAnnotation? typeOf(String id) {
      for (final p in parameters) {
        if (p.name?.lexeme == id) return p.type;
      }
      if (owner is ClassDeclaration) {
        if (owner.namePart case PrimaryConstructorDeclaration(
          :final formalParameters,
        )) {
          for (final p in formalParameters.parameters) {
            if (p.isFinal && p.name?.lexeme == id) return p.type;
          }
        }
        for (final field in owner.body.members.whereType<FieldDeclaration>()) {
          if (!field.isStatic &&
              field.fields.isFinal &&
              field.fields.variables.any((v) => v.name.lexeme == id)) {
            return field.fields.type;
          }
        }
      }
      return null;
    }

    if (receiver == null && typeOf(call.methodName.name) != null) return null;
    final type = receiver is SimpleIdentifier ? typeOf(receiver.name) : null;
    AnnotatedNode? candidate;
    if (type is NamedType) {
      final cls = files.lookup(
        node,
        type.name.lexeme,
        prefix: type.importPrefix?.name.lexeme,
      );
      if (cls is ClassDeclaration) {
        candidate = _member(cls, call.methodName.name);
      }
    } else if (type == null) {
      candidate = files.callable(node, call);
    }
    if (candidate == null || _sequences(candidate).isEmpty) return null;
    if (candidate is MethodDeclaration && candidate.body is EmptyFunctionBody) {
      final rule = _sequences(candidate).singleOrNull;
      if (rule == null) {
        unsupported(call.offset, 'Provide one implementation binding.');
      }
      try {
        final target = _implementation(candidate, rule, files);
        return (
          target,
          '${declarationScope(candidate)}${candidate.name.lexeme}',
        );
      } on Problem catch (error) {
        _dependency(files, candidate, call.offset, error);
      }
    }
    return (candidate, null);
  }
}
