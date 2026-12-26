import 'package:analyzer/dart/ast/ast.dart';

/// No equation was produced. [offset] identifies the rejected AST node.
final class const UnsupportedTranslation(final int offset, final String reason)
    implements Exception {
  @override
  String toString() => 'Unsupported translation at $offset: $reason';
}

Never _reject(AstNode node, String reason) =>
    throw UnsupportedTranslation(node.offset, reason);

/// One step over an arbitrary item of [source], in iteration order.
///
/// Start with [destination] or a fresh empty collection. When [guard] holds,
/// append [value], append all its elements if [spread], or write [key] in
/// a map. Otherwise the output is unchanged. The result is the final state.
///
/// Terms use infix arithmetic, comparisons, boolean operators and `?:`.
/// `nil` denotes null. `element` is the current item, `index` the zero-based
/// index, `key` and `value` the components of a map entry. Other pair
/// components are `first` and `second`. Symbols are independent of local names.
final class CollectionEquation {
  CollectionEquation._(
    this.source,
    this.destination,
    _Step step,
    Map<String, String> parameters,
    List<String> evaluations,
  ) : guard = step.guard,
      key = step.key,
      value = step.value,
      spread = step.spread,
      parameters = Map.unmodifiable(parameters),
      evaluations = List.unmodifiable(evaluations);

  /// Parameter names to symbols in declaration order. Function parameters
  /// are uninterpreted functions (`isFnN` for predicates, `fnN` otherwise).
  final Map<String, String> parameters;

  /// Input parameter or receiver (`self`), optionally with a view.
  final String source;

  /// Returned list parameter for an in-place append. Null for fresh output.
  final String? destination;

  /// Predicate for emitting an item or writing an entry.
  final String guard;

  /// Value expression when [guard] holds.
  final String value;

  /// Key expression for a map write. Null for a list append.
  final String? key;

  /// Whether [value] contributes a whole sequence.
  final bool spread;

  /// Initializers evaluated eagerly at the beginning of each iteration.
  /// Retained even for unused locals so range checks cannot disappear.
  final List<String> evaluations;

  /// Output before reading the first input item.
  String get initial => destination ?? (key == null ? '[]' : '{}');

  /// Recurrence for the next output, where `out` is the previous prefix.
  String get next {
    final write = key != null
        ? 'put(out, $key, $value)'
        : '${spread ? "concat" : "append"}(out, $value)';
    return guard == 'true' ? write : '($guard ? $write : out)';
  }

  /// Serializable equations for inspection or a proof report.
  Map<String, Object> toJson() => {
    'parameters': parameters,
    'source': source,
    'initial': initial,
    'next': next,
    'destination': ?destination,
    if (evaluations.isNotEmpty) 'evaluate': evaluations,
    'guard': guard,
    'key': ?key,
    'value': value,
    'spread': spread,
  };
}

/// Derive a guarded output equation from a method or function [body].
///
/// Supports a single collection-for or a for-in appending to a fresh or
/// supplied list. [pureGetters] and [pureCalls] opt into explicit assumptions
/// about total, deterministic projections and functions. Use a leading dot
/// for an instance method (e.g. `.toDouble`). Calls through function-typed
/// parameters always have this assumption. Throws [UnsupportedTranslation]
/// on unsupported syntax, unresolved bindings and unmodelled effects.
CollectionEquation translateCollection(
  FunctionBody body, {
  Set<String> pureGetters = const {},
  Set<String> pureCalls = const {},
}) => _forBody(body, pureGetters, pureCalls).body(body);

/// Interpret a specification independently in the function's parameter scope.
CollectionEquation translateLaw(Expression result, FunctionBody body) =>
    _forBody(body, const {}, const {}).literal(result);

_Translator _forBody(
  FunctionBody body,
  Set<String> pureGetters,
  Set<String> pureCalls,
) {
  final parent = body.parent;
  final parameters = switch (parent) {
    MethodDeclaration() => parent.parameters,
    FunctionExpression() => parent.parameters,
    _ => _reject(body, 'Expected a method or function.'),
  };
  final receiver =
      parent is MethodDeclaration &&
      !parent.isStatic &&
      parent.parent?.parent is ExtensionDeclaration;
  return _Translator(parameters, receiver, pureGetters, pureCalls);
}

/// Used by the list checker to bind a contract in the original signature.
CollectionEquation translateSpecification(
  ListLiteral list,
  FormalParameterList? parameters,
) => _Translator(parameters, false, const {}, const {}).literal(list);

final class const _Step(
  final String value, {
  final String guard = 'true',
  final String? key,
  final bool spread = false,
});

typedef _Scope = Map<String, String>;

final class _Translator(
  final FormalParameterList? signature,
  final bool receiver,
  final Set<String> getters,
  final Set<String> calls,
) {
  final _parameters = <String, String>{};
  final _callbacks = <String, int>{};
  final _types = <String, String>{};
  final _evaluations = <String>[];
  late final String _source;
  String? _destination;
  String? _sink;
  int _budget = 32768;

  String _term(AstNode site, String text) {
    _budget -= text.length;
    if (_budget < 0) _reject(site, 'Expression expansion limit exceeded.');
    return text;
  }

  _Scope _scope() {
    final scope = <String, String>{};
    for (final (i, p)
        in (signature?.parameters ?? <FormalParameter>[]).indexed) {
      final name = p.name?.lexeme;
      if (name == null || name == '_' || p.functionTypedSuffix != null) {
        _reject(p, 'Use named parameters and Function types.');
      }
      final type = p.type;
      if (type is GenericFunctionType) {
        if (type.typeParameters != null ||
            type.question != null ||
            !type.parameters.parameters.every((p) => p.isRequiredPositional)) {
          _reject(p, 'Expected a non-nullable positional callback.');
        }
        final predicate = type.returnType?.toSource() == 'bool';
        _parameters[name] = predicate ? 'isFn$i' : 'fn$i';
        _callbacks[name] = type.parameters.parameters.length;
      } else {
        _parameters[name] = scope[name] = 'p$i';
        if (type is NamedType &&
            type.importPrefix == null &&
            type.question == null) {
          _types[name] = type.name.lexeme;
        }
      }
    }
    return scope;
  }

  CollectionEquation body(FunctionBody body) {
    if (body.isAsynchronous || body.isGenerator) {
      _reject(body, 'Expected a synchronous collection.');
    }
    if (body is ExpressionFunctionBody) return literal(body.expression);
    if (body is! BlockFunctionBody) _reject(body, 'Expected a function body.');
    final statements = body.block.statements;
    if (statements case [ReturnStatement(expression: final result?)]) {
      return literal(result);
    }
    final scope = _scope();
    if (statements.length < 2 ||
        statements.length > 3 ||
        statements.last is! ReturnStatement) {
      _reject(body, 'Expected one loop followed by return.');
    }
    final result = (statements.last as ReturnStatement).expression;
    if (result is! SimpleIdentifier) _reject(body, 'Return the output list.');
    _sink = result.name;
    if (statements.length == 3) {
      final local = _local(statements.first);
      final init = local.initializer;
      if (local.name.lexeme != _sink ||
          _parameters.containsKey(_sink) ||
          init is! ListLiteral ||
          init.constKeyword != null ||
          init.elements.isNotEmpty) {
        _reject(local, 'Initialize the returned list with [].');
      }
    } else {
      if (_types[_sink] != 'List') {
        _reject(result, 'Expected a list parameter.');
      }
      _destination = scope.remove(_sink);
    }
    final loop = statements[statements.length - 2];
    if (loop is! ForStatement || loop.awaitKeyword != null) {
      _reject(loop, 'Expected a synchronous for-in.');
    }
    _bind(loop.forLoopParts, scope);
    final step = _statement(loop.body, scope, leading: true);
    return _finish(step);
  }

  // A where/map pipeline is lazy until toList. Restrict it to a single
  // filter before a single map so no eager evaluations are lost or moved.
  CollectionEquation _pipeline(MethodInvocation end, _Scope scope) {
    bool plain(MethodInvocation e, String name) =>
        e.methodName.name == name &&
        e.target != null &&
        !e.isNullAware &&
        !e.isCascaded &&
        e.typeArguments == null;
    final options = end.argumentList.arguments;
    if (!plain(end, 'toList') ||
        options.isNotEmpty &&
            !(options.singleOrNull is NamedArgument &&
                (options.single as NamedArgument).name.lexeme == 'growable' &&
                options.single.argumentExpression is BooleanLiteral)) {
      _reject(end, 'Materialize a direct where or map with toList().');
    }
    Expression cursor = end.target!;
    String? consume(String name) {
      final invocation = cursor;
      if (invocation is! MethodInvocation || !plain(invocation, name)) {
        return null;
      }
      final f = invocation.argumentList.arguments.singleOrNull;
      if (f is! FunctionExpression ||
          f.body.isAsynchronous ||
          f.body.isGenerator ||
          f.typeParameters != null) {
        _reject(invocation, 'Expected a synchronous inline function.');
      }
      final parameter = f.parameters?.parameters.singleOrNull;
      final body = f.body;
      if (parameter == null ||
          !parameter.isRequiredPositional ||
          parameter.name == null ||
          parameter.type != null ||
          parameter.functionTypedSuffix != null ||
          body is! ExpressionFunctionBody) {
        _reject(f, 'Use an expression with a single inferred parameter.');
      }
      final local = {...scope};
      _declare(local, parameter.name!.lexeme, 'element', parameter);
      cursor = invocation.target!;
      return _expr(body.expression, local);
    }

    final value = consume('map');
    final guard = consume('where');
    final source = cursor;
    if (source is! SimpleIdentifier ||
        !const {'List', 'Iterable'}.contains(_types[source.name]) ||
        (value == null && guard == null)) {
      _reject(cursor, 'Start with a List or Iterable parameter.');
    }
    _source = scope[source.name]!;
    return _finish(_Step(value ?? 'element', guard: guard ?? 'true'));
  }

  CollectionEquation literal(Expression result) {
    final scope = _scope();
    if (result is MethodInvocation) return _pipeline(result, scope);
    final items = switch (result) {
      ListLiteral(constKeyword: null) => result.elements,
      SetOrMapLiteral(constKeyword: null) => result.elements,
      _ => _reject(result, 'Expected a list or map comprehension.'),
    };
    final loop = items.singleOrNull;
    if (loop is! ForElement || loop.awaitKeyword != null) {
      _reject(result, 'Expected exactly one synchronous collection-for.');
    }
    _bind(loop.forLoopParts, scope);
    final step = _element(loop.body, scope);
    if ((step.key != null) != (result is SetOrMapLiteral)) {
      _reject(result, 'Expected list values or map entries.');
    }
    return _finish(step);
  }

  CollectionEquation _finish(_Step step) => CollectionEquation._(
    _source,
    _destination,
    step,
    _parameters,
    _evaluations,
  );

  void _declare(_Scope scope, String name, String term, AstNode site) {
    if (name == '_' ||
        name == _sink ||
        scope.containsKey(name) ||
        _parameters.containsKey(name)) {
      _reject(site, 'Expected a fresh local name.');
    }
    scope[name] = term;
  }

  void _bind(ForLoopParts loop, _Scope scope) {
    if (loop is! ForEachParts) _reject(loop, 'Expected for-in.');
    final input = loop.iterable;
    _source = switch (input) {
      ThisExpression() when receiver => 'self',
      SimpleIdentifier() when scope.containsKey(input.name) =>
        scope[input.name]!,
      SimpleIdentifier()
          when receiver &&
              !_parameters.containsKey(input.name) &&
              const {'entries', 'indexed'}.contains(input.name) =>
        'self.${input.name}',
      PropertyAccess(target: ThisExpression(), isNullAware: false)
          when receiver &&
              const {'entries', 'indexed'}.contains(input.propertyName.name) =>
        'self.${input.propertyName.name}',
      PrefixedIdentifier()
          when scope.containsKey(input.prefix.name) &&
              (const {'entries', 'indexed'}.contains(input.identifier.name) ||
                  getters.contains(input.identifier.name)) =>
        '${scope[input.prefix.name]}.${input.identifier.name}',
      _ => _reject(input, 'Use a receiver or parameter as the input.'),
    };
    final indexed = _source.endsWith('.indexed');
    final entries = _source.endsWith('.entries');
    switch (loop) {
      case ForEachPartsWithDeclaration(:final loopVariable):
        if (loopVariable.type != null || indexed || entries) {
          _reject(loop, 'Use an inferred item or destructure the view.');
        }
        _declare(scope, loopVariable.name.lexeme, 'element', loopVariable);
      case ForEachPartsWithPattern(:final pattern):
        if (pattern is RecordPattern &&
            !entries &&
            pattern.fields.length == 2 &&
            pattern.fields.every((f) => f.name == null)) {
          for (final (i, field) in pattern.fields.indexed) {
            _pattern(
              field.pattern,
              scope,
              indexed ? ['index', 'element'][i] : ['first', 'second'][i],
            );
          }
        } else if (pattern is ObjectPattern &&
            entries &&
            pattern.type.toSource() == 'MapEntry' &&
            pattern.fields.length == 2 &&
            pattern.fields.map((f) => f.effectiveName).toSet().containsAll({
              'key',
              'value',
            })) {
          for (final field in pattern.fields) {
            _pattern(field.pattern, scope, field.effectiveName!);
          }
        } else {
          _reject(pattern, 'Expected a positional pair or MapEntry pattern.');
        }
      default:
        _reject(loop, 'Bind a fresh iteration variable.');
    }
  }

  void _pattern(DartPattern pattern, _Scope scope, String term) {
    if (pattern is! DeclaredVariablePattern || pattern.type != null) {
      _reject(pattern, 'Expected an untyped variable pattern.');
    }
    _declare(scope, pattern.name.lexeme, term, pattern);
  }

  VariableDeclaration _local(Statement statement) {
    if (statement is VariableDeclarationStatement) {
      final list = statement.variables;
      final v = list.variables.singleOrNull;
      if (list.isFinal &&
          !list.isLate &&
          list.type == null &&
          v?.initializer != null) {
        return v!;
      }
    }
    _reject(statement, 'Expected one initialized final local.');
  }

  _Step _statement(Statement s, _Scope scope, {bool leading = false}) {
    switch (s) {
      case Block(:final statements) when statements.isNotEmpty:
        final nested = {...scope};
        if (statements.length > 1 && !leading) {
          _reject(s, 'Declare eager locals at the beginning of the loop.');
        }
        for (final init in statements.take(statements.length - 1)) {
          final local = _local(init);
          final term = _expr(local.initializer!, nested);
          _evaluations.add(term);
          _declare(nested, local.name.lexeme, term, local);
        }
        return _statement(statements.last, nested);
      case IfStatement():
        return _branch(
          s.expression,
          s.caseClause,
          scope,
          (yes) => _statement(s.thenStatement, yes),
          s.elseStatement == null
              ? null
              : () => _statement(s.elseStatement!, scope),
        );
      case ExpressionStatement(expression: MethodInvocation call)
          when !call.isCascaded &&
              !call.isNullAware &&
              call.typeArguments == null:
        final target = call.target;
        final arg = call.argumentList.arguments.singleOrNull;
        final operation = call.methodName.name;
        if (target is SimpleIdentifier &&
            target.name == _sink &&
            (operation == 'add' || operation == 'addAll') &&
            arg is Expression) {
          return _Step(_expr(arg, scope), spread: operation == 'addAll');
        }
    }
    _reject(s, 'Expected one guarded append to the returned list.');
  }

  _Step _element(CollectionElement e, _Scope scope) {
    switch (e) {
      case IfElement():
        return _branch(
          e.expression,
          e.caseClause,
          scope,
          (yes) => _element(e.thenElement, yes),
          e.elseElement == null ? null : () => _element(e.elseElement!, scope),
        );
      case NullAwareElement():
        final value = _expr(e.value, scope);
        return _Step(value, guard: '($value != nil)');
      case SpreadElement(isNullAware: false):
        return _Step(_expr(e.expression, scope), spread: true);
      case MapLiteralEntry(keyQuestion: null, valueQuestion: null):
        final key = _expr(e.key, scope);
        return _Step(_expr(e.value, scope), key: key);
      case Expression():
        return _Step(_expr(e, scope));
      default:
        _reject(e, 'Expected a guarded value, spread or map entry.');
    }
  }

  _Step _branch(
    Expression test,
    CaseClause? clause,
    _Scope scope,
    _Step Function(_Scope) thenBranch,
    _Step Function()? elseBranch,
  ) {
    final yesScope = {...scope};
    var condition = _expr(test, scope);
    if (clause != null) {
      final guarded = clause.guardedPattern;
      final pattern = guarded.pattern;
      if (pattern is! NullCheckPattern || guarded.whenClause != null) {
        _reject(clause, 'Only case final name? is supported.');
      }
      _pattern(pattern.pattern, yesScope, condition);
      condition = '($condition != nil)';
    }
    final yes = thenBranch(yesScope);
    final no = elseBranch?.call();
    if (no == null) {
      final guard = yes.guard == 'true'
          ? condition
          : '($condition && ${yes.guard})';
      return _Step(
        yes.value,
        guard: _term(test, guard),
        key: yes.key,
        spread: yes.spread,
      );
    }
    if (yes.spread != no.spread || (yes.key == null) != (no.key == null)) {
      _reject(test, 'Both branches must have the same kind of output.');
    }
    String choose(String a, String b) => _term(test, '($condition ? $a : $b)');
    return _Step(
      choose(yes.value, no.value),
      guard: choose(yes.guard, no.guard),
      key: yes.key == null ? null : choose(yes.key!, no.key!),
      spread: yes.spread,
    );
  }

  String _expr(Expression e, _Scope scope) {
    String read(Expression child) => _expr(child, scope);
    final term = switch (e) {
      ParenthesizedExpression() => read(e.expression),
      SimpleIdentifier() when scope.containsKey(e.name) => scope[e.name]!,
      BooleanLiteral() => e.value.toString(),
      NullLiteral() => 'nil',
      IntegerLiteral()
          when RegExp(r'^[0-9][0-9_]*$').hasMatch(e.literal.lexeme) =>
        BigInt.parse(
          e.literal.lexeme.replaceAll('_', ''),
          radix: 10,
        ).toString(),
      PrefixExpression() when const {'!', '-'}.contains(e.operator.lexeme) =>
        '(${e.operator.lexeme}${read(e.operand)})',
      BinaryExpression()
          when const {
            '==',
            '!=',
            '&&',
            '||',
            '<',
            '>',
            '<=',
            '>=',
            '+',
            '-',
            '*',
          }.contains(e.operator.lexeme) =>
        '(${read(e.leftOperand)} ${e.operator.lexeme} ${read(e.rightOperand)})',
      ConditionalExpression() =>
        '(${read(e.condition)} ? ${read(e.thenExpression)} : ${read(e.elseExpression)})',
      RecordLiteral()
          when e.fields.length == 2 && e.fields.every((f) => f is Expression) =>
        'pair(${e.fields.map((f) => read(f.fieldExpression)).join(",")})',
      PrefixedIdentifier() when getters.contains(e.identifier.name) =>
        'get_${_identifier(e.identifier)}(${read(e.prefix)})',
      PropertyAccess(target: final target?, isNullAware: false)
          when !e.isCascaded && getters.contains(e.propertyName.name) =>
        'get_${_identifier(e.propertyName)}(${read(target)})',
      MethodInvocation()
          when !e.isCascaded && !e.isNullAware && e.typeArguments == null =>
        _call(e, scope),
      _ => _reject(e, 'Unbound name, effect or unsupported expression: $e.'),
    };
    return _term(e, term);
  }

  String _identifier(SimpleIdentifier id) {
    if (!RegExp(r'^[a-zA-Z_]\w*$').hasMatch(id.name)) {
      _reject(id, 'Use an ASCII identifier for an external symbol.');
    }
    return id.name;
  }

  String _call(MethodInvocation call, _Scope scope) {
    final name = call.methodName.name;
    final target = call.target;
    final args = call.argumentList.arguments;
    if (target == null && _callbacks.containsKey(name)) {
      if (_callbacks[name] != args.length ||
          args.any((a) => a is NamedArgument)) {
        _reject(call, 'Wrong callback argument list.');
      }
      final values = args.map((a) => _expr(a.argumentExpression, scope));
      return '${_parameters[name]}(${values.join(",")})';
    }
    final values = <String>[];
    final method = target != null;
    if (!calls.contains(method ? '.$name' : name) ||
        !method && (scope.containsKey(name) || name == _sink)) {
      _reject(call, 'Unmodelled call to $name.');
    }
    if (target != null) values.add(_expr(target, scope));
    final symbol = _identifier(call.methodName);
    // Keep different named argument layouts distinct, including their order.
    final layout = StringBuffer(
      '${method ? "method" : "call"}_${symbol.length}_$symbol',
    );
    for (final a in args) {
      if (a is NamedArgument) {
        final label = a.name.lexeme;
        if (!RegExp(r'^[a-zA-Z_]\w*$').hasMatch(label)) {
          _reject(a, 'Invalid label.');
        }
        layout.write('_${label.length}_$label');
      } else {
        layout.write('_0');
      }
      values.add(_expr(a.argumentExpression, scope));
    }
    return '$layout(${values.join(",")})';
  }
}
