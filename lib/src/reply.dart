part of 'sequence.dart';

typedef _Validation = ({Statement statement, int before, _ReplyFrame frame});

// An ordered prefix of validation statements may be interleaved with
// sequence steps. They can stop a successful path only by throwing. No
// conditional calls, returns, assignments or ignored boolean tests.
bool _rejects(Statement stmt) {
  if (stmt is! IfStatement ||
      stmt.caseClause != null ||
      stmt.elseStatement != null) {
    return false;
  }
  final branch = stmt.thenStatement;
  final action = branch is Block ? branch.statements.singleOrNull : branch;
  return action is ExpressionStatement && action.expression is ThrowExpression;
}

Expression? _read(Statement s) => switch (s) {
  VariableDeclarationStatement(:final variables)
      when variables.variables.length == 1 &&
          _immutable(variables.variables.single) =>
    variables.variables.single.initializer,
  ExpressionStatement(:final expression) => expression,
  _ => null,
};

Expression? _asserted(Expression e) => switch (_unwrap(e)) {
  PostfixExpression(:final operand, :final operator)
      when operator.lexeme == '!' =>
    operand,
  _ => null,
};

/// Return a stable path under a given interpretation of its root.
String? _path(Expression raw, String? Function(SimpleIdentifier) resolve) {
  final e = _unwrap(raw);
  if (e is SimpleIdentifier) return resolve(e);
  if (_property(e) case (final name, final receiver)) {
    final path = _path(receiver, resolve);
    if (path != null) return '$path.$name';
  }
  return null;
}

final class _ReplyFrame {
  final replies = <VariableDeclaration, int>{};
  final aliases = <VariableDeclaration, String>{};

  bool accepts(Statement stmt) {
    if (replies.isEmpty) return false;
    if (_rejects(stmt)) {
      return _predicateShape((stmt as IfStatement).expression);
    }
    final read = _read(stmt);
    if (read == null) return false;
    final value = _asserted(read) ?? read;
    if (_property(_unwrap(value)) == null && _asserted(read) == null) {
      return false;
    }
    return _path(
          value,
          (id) => replies.containsKey(_local(id)) ? id.name : null,
        ) !=
        null;
  }

  bool _predicateShape(Expression raw) {
    final e = _unwrap(raw);
    if (e is PrefixExpression && e.operator.lexeme == '!') {
      return _predicateShape(e.operand);
    }
    if (e is BinaryExpression) {
      return const {
            '&&',
            '||',
            '==',
            '!=',
            '<',
            '>',
            '<=',
            '>=',
          }.contains(e.operator.lexeme) &&
          _predicateShape(e.leftOperand) &&
          _predicateShape(e.rightOperand);
    }
    return e is IntegerLiteral ||
        e is BooleanLiteral ||
        e is NullLiteral ||
        _path(e, (id) => id.name) != null;
  }
}

// Separate true and false so a nullable flag that was merely checked
// against false cannot establish an affirmative answer. Integer signs
// encode the disjoint possibilities null (<0), false (0) and true (>0).
// For presence-only checks the two nonnegative cases are indistinguishable.
typedef _Test = ({logic.Fact yes, logic.Fact no});
_Test _boolean(logic.Fact yes) => (yes: yes, no: yes.not);

final class _ReplyLogic(
  final ProofSources files,
  final Clause clause,
  final int source,
  final String? via,
) {
  final checks = <ReplyCheck>[];
  final facts = <logic.Fact>[];
  final flags = <String>{};
  final numbers = <String>{};
  var usedGetter = false;

  void _require(AstNode at, logic.Fact condition, String text) {
    checks.add(
      ReplyCheck(uri: files.uri(at), line: _line(files, at), condition: text),
    );
    facts.add(condition);
  }

  logic.Fact goal(Expression e) => _predicate(
    e,
    (expr) => _path(expr, (id) => id.name == 'reply' ? 'reply' : null),
    (at) => throw Problem(
      clause.offset,
      'invalid_contract',
      'Use reply fields, !, &&, || and comparisons to integers, true, false or null.',
    ),
  ).yes;

  _Test _predicate(
    Expression raw,
    String? Function(Expression) path,
    Never Function(AstNode) invalid,
  ) {
    final e = _unwrap(raw);
    _Test visit(Expression child) => _predicate(child, path, invalid);
    if (e is PrefixExpression && e.operator.lexeme == '!') {
      final child = visit(e.operand);
      return (yes: child.no, no: child.yes);
    }
    if (e is BinaryExpression) {
      final op = e.operator.lexeme;
      if (op == '&&' || op == '||') {
        final a = visit(e.leftOperand), b = visit(e.rightOperand);
        // Right operand is evaluated only if the left requires it.
        return op == '&&'
            ? (yes: a.yes.and(b.yes), no: a.no.or(a.yes.and(b.no)))
            : (yes: a.yes.or(a.no.and(b.yes)), no: a.no.and(b.no));
      }
      final left = _unwrap(e.leftOperand), right = _unwrap(e.rightOperand);
      final swap =
          left is BooleanLiteral ||
          left is NullLiteral ||
          left is IntegerLiteral;
      final literal = swap ? left : right;
      final name = path(swap ? right : left);
      if (name == null) invalid(e);
      final value = Linear.variable(name);
      if (literal is IntegerLiteral) {
        if (flags.contains(name) || literal.value == null) invalid(e);
        numbers.add(name);
        // A missing numeric field has no value. Keep its presence separate
        // so zero or a negative status can never be mistaken for null.
        final present = logic.le(logic.zero, value);
        final n = Linear.variable('#$name');
        final k = Linear.number(BigInt.from(literal.value!));
        if (op == '==' || op == '!=') {
          final same = present.and(logic.equal(n, k));
          return _boolean(op == '==' ? same : same.not);
        }
        final (a, b) = swap ? (k, n) : (n, k);
        final comparison = switch (op) {
          '<' => logic.lt(a, b),
          '<=' => logic.le(a, b),
          '>' => logic.lt(b, a),
          '>=' => logic.le(b, a),
          _ => invalid(e),
        };
        return (yes: present.and(comparison), no: present.and(comparison.not));
      }
      if (op != '==' && op != '!=') invalid(e);
      logic.Fact equal;
      if (literal is NullLiteral) {
        equal = logic.lt(value, logic.zero);
      } else if (literal is BooleanLiteral) {
        if (numbers.contains(name)) invalid(e);
        flags.add(name);
        equal = literal.value
            ? logic.lt(logic.zero, value)
            : logic.equal(value, logic.zero);
      } else {
        invalid(e);
      }
      return _boolean(op == '==' ? equal : equal.not);
    }
    final name = path(e);
    if (name == null || numbers.contains(name)) invalid(e);
    flags.add(name);
    final value = Linear.variable(name);
    return (
      yes: logic.lt(logic.zero, value),
      no: logic.equal(value, logic.zero),
    );
  }

  Never _invalid(AstNode at) => throw Problem(
    clause.offset,
    'success_guard',
    '${files.location(at, at.offset)}: use a throw guard on the selected final reply '
        'or a checked extension getter.',
  );

  void _guard(IfStatement guard, String? Function(Expression) path) {
    final test = _predicate(guard.expression, path, _invalid);
    _require(guard, test.no, '!(${guard.expression.toSource()})');
  }

  void add(_Validation validation) {
    final (:statement, :frame, before: _) = validation;
    String? resolve(SimpleIdentifier id) {
      final local = _local(id);
      if (local == null) return null;
      return frame.replies[local] == source ? 'reply' : frame.aliases[local];
    }

    String? path(Expression read) {
      final name = _path(read, resolve);
      if (name == null || via == null) return name;
      final prefix = 'reply.${via!.split('.').last}';
      if (name != prefix && !name.startsWith('$prefix.')) return name;
      // Only a guaranteed read can supply unconditional getter facts.
      // A short-circuited operand must not validate the whole predicate.
      for (AstNode? n = read; n != null && n != statement; n = n.parent) {
        final parent = n.parent;
        if (parent is BinaryExpression &&
            (parent.operator.lexeme == '&&' ||
                parent.operator.lexeme == '||') &&
            parent.rightOperand == n) {
          _invalid(read);
        }
      }
      return _getter(read, via!) + name.substring(prefix.length);
    }

    if (statement is IfStatement) {
      _guard(statement, path);
      return;
    }
    final read = _read(statement)!;
    final asserted = _asserted(read);
    final name = path(asserted ?? read);
    if (name == null) _invalid(read);
    if (asserted != null) _present(read, name);
    if (statement is VariableDeclarationStatement) {
      frame.aliases[statement.variables.variables.single] = name;
    }
  }

  void _present(AstNode at, String path) => _require(
    at,
    logic.le(logic.zero, Linear.variable(path)),
    '$path != null',
  );

  // Specifying the extension is a dispatch assumption. Its body is
  // inspected at the read site, never inferred from the getter's spelling.
  String _getter(Expression read, String binding) {
    Never invalid() => throw Problem(
      clause.offset,
      'success_getter',
      '${files.location(read, read.offset)}: expected a unique synchronous '
          'extension getter $binding with throw guards and a direct field return.',
    );
    final parts = binding.split('.');
    final owner = files.lookup(read, parts.first);
    if (owner is! ExtensionDeclaration || parts.last.startsWith('_')) invalid();
    final getter = owner.body.members
        .whereType<MethodDeclaration>()
        .where((m) => !m.isStatic && m.isGetter && m.name.lexeme == parts.last)
        .singleOrNull;
    final body = getter?.body;
    if (body is! BlockFunctionBody || body.isAsynchronous || body.isGenerator) {
      invalid();
    }
    final statements = body.block.statements;
    final last = statements.lastOrNull;
    if (last is! ReturnStatement || last.expression == null) invalid();
    String? member(SimpleIdentifier id) =>
        id.name == parts.last ? null : 'reply.${id.name}';
    for (final stmt in statements.take(statements.length - 1)) {
      if (!_rejects(stmt)) invalid();
      _guard(stmt as IfStatement, (e) => _path(e, member));
    }
    final returned = last.expression!;
    final asserted = _asserted(returned);
    final path = _path(asserted ?? returned, member);
    if (path == null) invalid();
    if (asserted != null) _present(returned, path);
    usedGetter = true;
    return path;
  }

  Map<String, String> explain(Model model) {
    String value(String name, BigInt v) => v.isNegative
        ? 'null'
        : numbers.contains(name)
        ? model['#$name']?.toString() ?? 'present'
        : !flags.contains(name)
        ? 'present'
        : v == BigInt.zero
        ? 'false'
        : 'true';
    return Map.unmodifiable({
      for (final name in model.keys.toList()..sort())
        if (!name.startsWith('#')) name: value(name, model[name]!),
    });
  }
}
