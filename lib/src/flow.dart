part of 'sequence.dart';

// Bind a contract label to the actual declaration on this path. Comparing
// names alone would mistake a shadowing variable for a server response.
typedef _Bindings = Map<String, VariableDeclaration>;
typedef _Cursor = ({int next, _Bindings bindings});
const _start = <_Cursor>{(next: 0, bindings: {})};

final _capture = RegExp(r'^([a-zA-Z$][\w$]*|_[\w$]+)\s*=\s*(?![=>])');
final _identifier = RegExp('^$callPath\$');

final class _Step(
  final String source,
  final String target,
  final bool awaited,
  final String? capture,
  final Expression? pattern, {
  final String? yielded,
});

List<_Step> _parseSteps(String text, int offset) {
  Never invalid(String msg) => throw Problem(offset, 'invalid_contract', msg);
  final captures = <String>{};
  final unused = <String>{};
  final steps = <_Step>[];
  for (final source in text.split('->').map((s) => s.trim())) {
    if (source.startsWith('yield ')) {
      final value = source.substring(6).trim();
      if (!captures.contains(value)) {
        invalid('Use yield with a label bound by an earlier call.');
      }
      unused.remove(value);
      steps.add(_Step(source, '', false, null, null, yielded: value));
      continue;
    }
    var rest = source;
    final binding = _capture.firstMatch(rest);
    final label = binding?[1];
    if (binding != null) {
      if (!captures.add(label!)) {
        invalid('Duplicate sequence binding "$label".');
      }
      rest = rest.substring(binding.end);
    }
    final awaited = rest.startsWith('await ');
    if (awaited) rest = rest.substring(6).trimLeft();
    if (_identifier.hasMatch(rest)) {
      steps.add(_Step(source, rest, awaited, label, null));
      if (label != null) unused.add(label);
      continue;
    }
    const prefix = 'void f() { ';
    final parsed = parseString(
      content: '$prefix$rest; }',
      throwIfDiagnostics: false,
    );
    if (parsed.errors.isNotEmpty || parsed.unit.declarations.length != 1) {
      invalid('Invalid sequence step "$source".');
    }
    final function = parsed.unit.declarations.single as FunctionDeclaration;
    final block = (function.functionExpression.body as BlockFunctionBody).block;
    if (block.statements case [
      ExpressionStatement(expression: final MethodInvocation call),
    ]) {
      final target = invocationName(call);
      if (call.offset == prefix.length &&
          call.end == prefix.length + rest.length &&
          target != null &&
          _identifier.hasMatch(target) &&
          call.typeArguments == null) {
        for (final arg in call.argumentList.arguments) {
          if (!_validPattern(arg.argumentExpression)) {
            invalid('Unsupported argument pattern in "$source".');
          }
          unused.removeAll(_references(arg.argumentExpression));
        }
        steps.add(_Step(source, target, awaited, label, call));
        if (label != null) unused.add(label);
        continue;
      }
    }
    invalid(
      'Expected a direct call such as "saved = await api.save" or "cache.put(saved)".',
    );
  }
  if (unused.isNotEmpty) {
    invalid('Use "${unused.first}" in a later step or remove the binding.');
  }
  return steps;
}

// Labels are read only in value positions, never as named argument keys,
// property names or method names.
Iterable<String> _references(Expression expression) sync* {
  final e = _unwrap(expression);
  if (e is SimpleIdentifier) {
    yield e.name;
  } else if (_property(e) case (_, final receiver)) {
    yield* _references(receiver);
  } else if (e is BinaryExpression) {
    yield* _references(e.leftOperand);
    yield* _references(e.rightOperand);
  } else if (_arguments(e) case final args?) {
    for (final a in args.arguments) {
      yield* _references(a.argumentExpression);
    }
  }
}

ArgumentList? _arguments(Expression e) => switch (e) {
  MethodInvocation(:final argumentList) ||
  InstanceCreationExpression(:final argumentList) ||
  DotShorthandInvocation(:final argumentList) ||
  DotShorthandConstructorInvocation(:final argumentList) => argumentList,
  _ => null,
};

bool _validPattern(Expression expression) {
  final e = _unwrap(expression);
  if (e is SimpleIdentifier ||
      e is ThisExpression ||
      e is NullLiteral ||
      e is IntegerLiteral ||
      e is BooleanLiteral ||
      e is SimpleStringLiteral ||
      e is DotShorthandPropertyAccess) {
    return true;
  }
  if (e is PrefixedIdentifier) return true;
  if (e is PropertyAccess) {
    return !e.isNullAware && e.target != null && _validPattern(e.target!);
  }
  if (e is BinaryExpression) {
    return const {'==', '!='}.contains(e.operator.lexeme) &&
        _validPattern(e.leftOperand) &&
        _validPattern(e.rightOperand);
  }
  final args = _arguments(e);
  final name = invocationName(e);
  if (name == null ||
      args == null ||
      !_identifier.hasMatch(name) ||
      (e is MethodInvocation && e.typeArguments != null)) {
    return false;
  }
  return args.arguments.every((a) => _validPattern(a.argumentExpression));
}

// Only blocks, direct declarations and structured branches are admitted by
// the sequence walker. Resolve the nearest declaration in those scopes.
VariableDeclaration? _local(SimpleIdentifier use) {
  AstNode? child = use;
  while (child != null && child is! FunctionBody) {
    final scope = child.parent;
    if (scope is Block) {
      for (final s in scope.statements) {
        if (s.offset > use.offset) break;
        if (s is! VariableDeclarationStatement) continue;
        for (final v in s.variables.variables) {
          if (v.name.lexeme == use.name && v.offset < use.offset) return v;
        }
      }
    }
    child = scope;
  }
  return null;
}

bool _immutable(VariableDeclaration variable) {
  final list = variable.parent as VariableDeclarationList;
  return !list.isLate && (list.isFinal || list.isConst);
}

bool _refersTo(SimpleIdentifier use, VariableDeclaration source) {
  SimpleIdentifier current = use;
  final seen = <VariableDeclaration>{};
  while (true) {
    final local = _local(current);
    if (local == source) return true;
    if (local == null || !_immutable(local) || !seen.add(local)) return false;
    final init = local.initializer;
    if (init == null) return false;
    final alias = _unwrap(init);
    if (alias is! SimpleIdentifier) return false;
    current = alias;
  }
}

(String, Expression)? _property(Expression e) => switch (e) {
  PrefixedIdentifier(:final prefix, :final identifier) => (
    identifier.name,
    prefix,
  ),
  PropertyAccess(
    isNullAware: false,
    target: final Expression t,
    :final propertyName,
  ) =>
    (propertyName.name, t),
  _ => null,
};

bool _match(Expression expected, Expression actual, _Bindings bindings) {
  final a = _unwrap(expected), b = _unwrap(actual);
  if (a is SimpleIdentifier) {
    if (a.name == '_') return true;
    final source = bindings[a.name];
    if (source != null) return b is SimpleIdentifier && _refersTo(b, source);
    return b is SimpleIdentifier && a.name == b.name;
  }
  if (_property(a) case (final name, final receiver)) {
    final property = _property(b);
    return property != null &&
        name == property.$1 &&
        _match(receiver, property.$2, bindings);
  }
  if (a is BinaryExpression) {
    return b is BinaryExpression &&
        a.operator.lexeme == b.operator.lexeme &&
        _match(a.leftOperand, b.leftOperand, bindings) &&
        _match(a.rightOperand, b.rightOperand, bindings);
  }
  if (_arguments(a) case final args?) {
    final other = _arguments(b);
    return other != null &&
        invocationName(a) == invocationName(b) &&
        _matchArguments(args, other, bindings);
  }
  if (a is SimpleStringLiteral) {
    return b is SimpleStringLiteral && a.value == b.value;
  }
  return a.toSource() == b.toSource();
}

bool _matchArguments(
  ArgumentList expected,
  ArgumentList actual,
  _Bindings bindings,
) {
  if (expected.arguments.length != actual.arguments.length) return false;
  final named = <String, Expression>{};
  final positional = <Expression>[];
  for (final a in actual.arguments) {
    if (a is NamedArgument) {
      if (named.containsKey(a.name.lexeme)) return false;
      named[a.name.lexeme] = a.argumentExpression;
    } else {
      positional.add(a.argumentExpression);
    }
  }
  var index = 0;
  for (final pattern in expected.arguments) {
    final value = pattern is NamedArgument
        ? named.remove(pattern.name.lexeme)
        : index < positional.length
        ? positional[index++]
        : null;
    if (value == null || !_match(pattern.argumentExpression, value, bindings)) {
      return false;
    }
  }
  return named.isEmpty && index == positional.length;
}
