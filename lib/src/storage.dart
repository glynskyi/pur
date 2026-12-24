part of 'sequence.dart';

/// Compare symbolic keys at the storage boundary. A call returning a Future
/// can still be detached. The independent @awaits rule checks that property.
void checkStorageKey(ClassDeclaration owner, Clause clause) {
  final rule = parseContractExpression(clause.text);
  if (rule is! MethodInvocation ||
      rule.target != null ||
      rule.methodName.name != 'sameKey' ||
      rule.typeArguments != null ||
      rule.argumentList.arguments.length != 2 ||
      !rule.argumentList.arguments.every((a) => a is SimpleIdentifier)) {
    throw Problem(
      clause.offset,
      'invalid_contract',
      'Use @ensures sameKey(reader, writer) with two member names.',
    );
  }
  final names = rule.argumentList.arguments
      .whereType<SimpleIdentifier>()
      .map((id) => id.name)
      .toList();
  if (names.first == names.last) {
    throw Problem(
      clause.offset,
      'invalid_contract',
      'Name two different repository members.',
    );
  }
  final accesses = <_StorageAccess>[];
  for (final name in names) {
    final member = owner.body.members
        .whereType<MethodDeclaration>()
        .where((m) => !m.isSetter && m.name.lexeme == name)
        .singleOrNull;
    if (member == null) {
      unsupported(clause.offset, 'Declare $name directly on this class.');
    }
    accesses.add(_StorageAccess(owner, member));
  }
  final read = accesses.first.reading ? accesses.first : accesses.last;
  final write = accesses.first.reading ? accesses.last : accesses.first;
  if (!read.reading || write.reading) {
    unsupported(clause.offset, 'Pair one storage read with one write.');
  }
  final pair = '${read.name} and ${write.name}';
  if (read.store != write.store || read.channel != write.channel) {
    throw Problem(
      write.call.offset,
      'key_mismatch',
      '$pair must use the same store and compatible accessors. Found ${read.store}.${read.operation} and ${write.store}.${write.operation}.',
    );
  }
  final a = read.parts, b = write.parts;
  if (a.length != b.length || a.indexed.any((it) => it.$2 != b[it.$1])) {
    throw Problem(
      write.key.offset,
      'key_mismatch',
      '${read.name} reads ${read.description} but ${write.name} writes ${write.description}. '
          'The next read can still see the previous value.',
    );
  }
}

const _pairs = {
  'get': 'put',
  'read': 'write',
  'getString': 'setString',
  'getStringList': 'setStringList',
  'getBool': 'setBool',
  'getInt': 'setInt',
  'getDouble': 'setDouble',
};

// Keep typed parameters separate from literal text, even when both print
// the same. A local called "key" in two functions proves nothing by itself.
typedef _KeyPart = ({String? type, String value});

final class _StorageAccess(
  final ClassDeclaration owner,
  final MethodDeclaration member,
) {
  String get name => member.name.lexeme;
  late final call = _find();
  late final operation = call.methodName.name;
  late final reading = _pairs.containsKey(operation);
  late final channel = _pairs[operation] ?? operation;
  late final store = _receiver();
  late final key = call.argumentList.arguments.first.argumentExpression;
  late final parts = _parts(key, {}).toList();

  String get description {
    final label = key.toSource();
    if (key is! SimpleIdentifier) return label;
    final resolved = parts
        .map((p) => p.type == null ? p.value : '\${${p.value}}')
        .join();
    return '$label ("$resolved")';
  }

  MethodInvocation _find() {
    final scan = _StorageCalls();
    member.body.accept(scan);
    final access = scan.calls.singleOrNull;
    if (access == null ||
        access.isCascaded ||
        access.isNullAware ||
        access.typeArguments != null ||
        access.realTarget is! SimpleIdentifier ||
        access.argumentList.arguments.any((a) => a is NamedArgument) ||
        access.argumentList.arguments.length !=
            (_pairs.containsKey(access.methodName.name) ? 1 : 2)) {
      unsupported(
        member.name.offset,
        '$name: use a single direct storage access with the key first.',
      );
    }
    final scope = access.thisOrAncestorOfType<FunctionBody>();
    if (scope == null || scope.isGenerator) {
      unsupported(access.offset, '$name: use a regular read or write method.');
    }
    // Narrow lexical scope keeps local aliases unambiguous. In particular
    // a catch or pattern binding may shadow the field or a key parameter.
    for (AstNode? p = access.parent; p != scope; p = p.parent) {
      if (p == null ||
          p is CatchClause ||
          p is ForStatement ||
          p is ForElement ||
          p is SwitchExpression ||
          p is SwitchStatement ||
          p is IfStatement && p.caseClause != null ||
          p is IfElement && p.caseClause != null) {
        unsupported(
          access.offset,
          '$name: move the storage access outside binding constructs.',
        );
      }
    }
    if (scope != member.body) {
      final closure = scope.parent;
      final wrapper = closure?.parent?.parent;
      if (closure is! FunctionExpression ||
          closure.parameters?.parameters.isEmpty != true ||
          wrapper is! MethodInvocation ||
          wrapper.methodName.name != 'synchronized' ||
          wrapper.argumentList.arguments.length != 1 ||
          !scope.isAsynchronous ||
          scope.isGenerator ||
          !_joined(wrapper, member.body, allowReturn: true) ||
          _unwrapWrapper(member.body) != wrapper) {
        unsupported(
          access.offset,
          '$name: keep storage access in the method or a joined synchronized callback.',
        );
      }
    }
    if (scan.mutable != null) {
      unsupported(
        scan.mutable!.offset,
        '$name: use immutable locals in the storage method.',
      );
    }
    return access;
  }

  Expression? _unwrapWrapper(FunctionBody body) {
    final value = directReturn(body);
    if (value != null) {
      final e = _unwrap(value);
      return e is AwaitExpression ? _unwrap(e.expression) : e;
    }
    if (body case BlockFunctionBody(
      block: Block(
        statements: [
          ExpressionStatement(expression: AwaitExpression(:final expression)),
        ],
      ),
    )) {
      return _unwrap(expression);
    }
    return null;
  }

  FormalParameter? _parameter(String id) => member.parameters?.parameters
      .where((p) => p.name?.lexeme == id)
      .singleOrNull;

  String _receiver() {
    final receiver = call.realTarget! as SimpleIdentifier;
    final id = receiver.name;
    final declaration = _local(receiver);
    if (declaration != null) {
      final value = declaration.initializer;
      if (_immutable(declaration) &&
          value is AwaitExpression &&
          value.expression is MethodInvocation &&
          invocationName(value.expression) == 'SharedPreferences.getInstance' &&
          (value.expression as MethodInvocation)
              .argumentList
              .arguments
              .isEmpty) {
        return 'SharedPreferences';
      }
      unsupported(
        receiver.offset,
        '$name: obtain preferences with final $id = await SharedPreferences.getInstance().',
      );
    }
    final primary = owner.namePart;
    final stable =
        primary is PrimaryConstructorDeclaration &&
            primary.formalParameters.parameters.any(
              (p) =>
                  p.isFinal &&
                  p.name?.lexeme == id &&
                  p is! SuperFormalParameter,
            ) ||
        owner.body.members.whereType<FieldDeclaration>().any(
          (f) =>
              f.fields.isFinal &&
              !f.fields.isLate &&
              f.fields.variables.any((v) => v.name.lexeme == id),
        );
    if (!stable || _parameter(id) != null) {
      unsupported(receiver.offset, '$name: use a final storage field.');
    }
    return id;
  }

  Iterable<_KeyPart> _parts(
    Expression expression,
    Set<VariableDeclaration> seen,
  ) sync* {
    final e = _unwrap(expression);
    if (e is SimpleStringLiteral) {
      yield (type: null, value: e.value);
      return;
    }
    if (e is StringInterpolation) {
      for (final part in e.elements) {
        switch (part) {
          case InterpolationString():
            yield (type: null, value: part.value);
          case InterpolationExpression():
            yield _input(part.expression);
        }
      }
      return;
    }
    if (e is SimpleIdentifier) {
      final local = _local(e);
      if (local == null &&
          e.offset >= member.offset &&
          e.end <= member.end &&
          _parameter(e.name) != null) {
        yield _input(e);
        return;
      }
      final declaration =
          local ??
          owner.body.members
              .whereType<FieldDeclaration>()
              .where((m) => m.isStatic && m.fields.isConst)
              .expand((m) => m.fields.variables)
              .where((v) => v.name.lexeme == e.name)
              .singleOrNull;
      if (declaration != null &&
          seen.add(declaration) &&
          _immutable(declaration) &&
          declaration.initializer != null) {
        yield* _parts(declaration.initializer!, seen);
        return;
      }
    }
    unsupported(
      e.offset,
      '$name: use a literal key, static const string, parameter, or an eager final alias.',
    );
  }

  _KeyPart _input(Expression expression) {
    final e = _unwrap(expression);
    final root = e is PrefixedIdentifier ? e.prefix : e;
    if (root is SimpleIdentifier &&
        root.offset >= member.offset &&
        root.end <= member.end &&
        _local(root) == null) {
      final parameter = _parameter(root.name);
      final type = parameter?.type?.toSource();
      if (type != null && parameter!.functionTypedSuffix == null) {
        return (type: type, value: e.toSource());
      }
    }
    unsupported(
      e.offset,
      '$name: interpolate a typed parameter or one property of it.',
    );
  }
}

final class _StorageCalls extends RecursiveAstVisitor<void> {
  final calls = <MethodInvocation>[];
  AstNode? mutable;

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName.name;
    if (_pairs.containsKey(name) || _pairs.containsValue(name)) calls.add(node);
    super.visitMethodInvocation(node);
  }

  @override
  void visitAssignmentExpression(AssignmentExpression node) => mutable = node;

  @override
  void visitPostfixExpression(PostfixExpression node) {
    if (node.operator.lexeme != '!') mutable = node;
    super.visitPostfixExpression(node);
  }

  @override
  void visitPrefixExpression(PrefixExpression node) {
    if (const {'++', '--'}.contains(node.operator.lexeme)) mutable = node;
    super.visitPrefixExpression(node);
  }
}
