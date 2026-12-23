part of 'proof.dart';

List<Clause> _clauses(AnnotatedNode node) => [
  if (node.documentationComment case final comment?)
    for (final token in comment.tokens) ?readClause(token),
];

bool _valueClause(Clause rule) =>
    rule.kind != 'ensures' || !rule.text.startsWith('case ');

extension on Proof {
  Iterable<_Value> _call(MethodInvocation call, _Path path) sync* {
    final target = call.methodName.name;
    if (node is! FunctionDeclaration ||
        call.realTarget != null ||
        call.isCascaded ||
        call.typeArguments != null ||
        path.env.containsKey(target)) {
      unsupported(
        call.offset,
        '$name: use a direct call between verified top-level functions.',
      );
    }
    final matches = (node.root as CompilationUnit).declarations
        .whereType<FunctionDeclaration>()
        .where((d) => d.name.lexeme == target && !d.isGetter && !d.isSetter);
    if (matches.length != 1) {
      unsupported(call.offset, '$name: $target must be declared in this file.');
    }
    final callee = matches.single;
    final rules = _clauses(callee).where(_valueClause);
    if (!rules.any((c) => c.kind == 'ensures') ||
        callee.functionExpression.typeParameters != null) {
      unsupported(
        call.offset,
        '$name: $target needs an @ensures clause and a non-generic signature.',
      );
    }
    final params = callee.functionExpression.parameters!.parameters;
    final args = call.argumentList.arguments;
    if (params.length != args.length) {
      unsupported(call.offset, 'Pass all arguments to $target explicitly.');
    }

    // Bind by parameter name, but evaluate arguments in caller source order.
    var states = [(path, <String, Object>{})];
    final available = {for (final p in params) p.name?.lexeme: p};
    final positional = params.where((p) => p.isPositional).iterator;
    for (final argument in args) {
      final key = argument is NamedArgument
          ? argument.name.lexeme
          : positional.moveNext()
          ? positional.current.name?.lexeme
          : null;
      final param = available.remove(key);
      if (param == null ||
          key == null ||
          param.isNamed != (argument is NamedArgument)) {
        unsupported(call.offset, 'Invalid argument list for $target.');
      }
      final updated = <(_Path, Map<String, Object>)>[];
      for (final (p, bindings) in states) {
        for (final (next, value) in _eval(
          argument.argumentExpression,
          p,
          null,
        )) {
          if (!_hasType(value, param.type?.toSource() ?? '')) {
            unsupported(argument.offset, 'Unexpected type for $key.');
          }
          updated.add((next, {...bindings, key: value}));
        }
      }
      states = updated;
    }
    final child = Proof._child(callee, target, _context)
      .._inputs.addAll(params.map((p) => p.name!.lexeme));
    for (final (caller, bindings) in states) {
      final frame = _Path(bindings, caller.facts, _context.decisions);
      for (final condition in rules.where((c) => c.kind == 'requires')) {
        final expression = child._parse(condition);
        for (final (witness, ok) in child._eval(expression, frame, condition)) {
          if (!child._bool(ok, condition.offset)) {
            final atCaller = _Path(
              caller.env,
              witness.facts,
              _context.decisions,
            ).describe(_inputs);
            throw Problem(
              call.offset,
              'requires_failed',
              '$name calls $target without establishing "${condition.text}". '
                  '$target(${witness.describe(child._inputs)})${atCaller.isEmpty ? "" : " for $atCaller"}.',
            );
          }
        }
      }
      for (final (returned, value) in child._execute(
        callee.functionExpression.body,
        frame,
      )) {
        if (!_hasType(value, callee.returnType?.toSource() ?? '')) {
          unsupported(call.offset, 'Unexpected return type from $target.');
        }
        yield (_Path(caller.env, returned.facts, _context.decisions), value);
      }
    }
  }

  // Getter evaluation is finite. Require one unambiguous declaration with
  // an unconditional contract to avoid assuming arbitrary Dart properties.
  Object _property(_EnumValue member, String key, int offset) {
    if (key == 'index') return _enums.index(member);
    final candidates = <MethodDeclaration>[];
    for (final declaration in (node.root as CompilationUnit).declarations) {
      final members = switch (declaration) {
        ExtensionDeclaration(:final body) => body.members,
        EnumDeclaration(:final body) => body.members,
        _ => const <ClassMember>[],
      };
      for (final method in members.whereType<MethodDeclaration>()) {
        if (_ownerType(method) == member.type &&
            method.isGetter &&
            !method.isStatic &&
            method.name.lexeme == key) {
          candidates.add(method);
        }
      }
    }
    if (candidates.length != 1) {
      unsupported(offset, 'Unknown or ambiguous getter ${member.type}.$key.');
    }
    final getter = candidates.single;
    final rules = _clauses(getter).where(_valueClause);
    if (rules.any((c) => c.kind == 'requires') ||
        !rules.any(
          (c) => const {'ensures', 'unique', 'increasing'}.contains(c.kind),
        )) {
      unsupported(offset, '$key needs an unconditional value contract.');
    }
    final child = Proof._child(getter, key, _context).._inputs.add('this');
    final frame = _Path(
      {'this': member, 'index': _enums.index(member)},
      [],
      _context.decisions,
    );
    final results = child._execute(getter.body, frame);
    if (results.length != 1 ||
        !_hasType(results.single.$2, getter.returnType?.toSource() ?? '')) {
      unsupported(
        offset,
        '$key must have a single concrete value for ${member.name}.',
      );
    }
    return results.single.$2;
  }
}
