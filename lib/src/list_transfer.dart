part of 'collections.dart';

/// Trace one input variant through the list that actually gets returned.
/// Unrelated branches can group or deduplicate their own variants. They
/// must filter by type first. Each selected item needs a direct mapper.
final class ListTransfer(
  final AnnotatedNode node,
  final String name,
  final FormalParameterList? parameters,
  final FunctionBody body,
  final Map<String, String> imports,
) {
  late final _models = _Models(node, imports);
  late final _param = parameters?.parameters.firstOrNull;
  late final _input = _param?.name?.lexeme;
  late final _base = _elementType(_param?.type);
  late final _outputs = _branches();
  final _references = <String, AstNode?>{};
  final _receivers = <AstNode>{};
  late final _types = _family();

  void check(Clause clause) {
    final (:type, :output) = readCase(clause);
    if (_input == null ||
        _input == '_' ||
        _base == null ||
        body.isAsynchronous ||
        body.isGenerator) {
      unsupported(
        body.offset,
        'Use a synchronous function with a List<T> first parameter.',
      );
    }
    if (invocationName(parseContractExpression(output)) == null) {
      throw Problem(
        clause.offset,
        'invalid_contract',
        'Describe the output call for each $type.',
      );
    }
    if (!_types.containsKey(type)) {
      throw Problem(
        clause.offset,
        'invalid_contract',
        '$type is not a declared $_base variant.',
      );
    }
    var matches = 0;
    for (final branch in _outputs) {
      try {
        if (_trace(branch, type, clause)) matches++;
      } on Problem catch (issue) {
        // Imported offsets are in another compilation unit. Anchor the
        // issue to this branch, retaining the callee and the failure reason.
        throw Problem(
          branch.offset,
          issue.code,
          '$name → $type: ${issue.message}',
        );
      }
    }
    if (matches != 1) {
      throw Problem(
        clause.offset,
        'mapping_failed',
        '$name: expected one returned mapping for $type, found $matches.',
      );
    }
    body.accept(_OnlyUses(_references, _receivers));
  }

  /// A single file contains the sealed root and the complete nominal tree.
  /// Only concrete leaves or the whole root case may be selected.
  Map<String, Set<String>> _family() {
    final base = _base!;
    final root = _models._find<ClassDeclaration>(base);
    final unit = root.root as CompilationUnit;
    final classes = unit.declarations.whereType<ClassDeclaration>();
    final paths = <String, Set<String>>{
      base: {base},
    };
    if (root.sealedKeyword == null) return paths;

    // Also cover a sealed subfamily selected by whereType<Subfamily>().
    void visit(String parent) {
      _models.variants(parent);
      for (final c in classes) {
        if (c.extendsClause?.superclass.toSource() != parent) continue;
        final child = c.namePart.typeName.lexeme;
        if (paths.containsKey(child) || c.namePart.typeParameters != null) {
          unsupported(
            node.offset,
            'Use a simple sealed family without generic variants.',
          );
        }
        paths[child] = {...paths[parent]!, child};
        if (c.sealedKeyword != null) visit(child);
      }
    }

    visit(base);
    return paths;
  }

  List<Expression> _branches() {
    final locals = <String, Expression>{};
    Expression? returned = directReturn(body);
    if (returned == null && body is BlockFunctionBody) {
      final statements = (body as BlockFunctionBody).block.statements;
      if (statements.lastOrNull case ReturnStatement(:final expression)) {
        for (final s in statements.take(statements.length - 1)) {
          final local = _local(s);
          if (local == null ||
              local.key == _input ||
              locals.containsKey(local.key)) {
            unsupported(
              s.offset,
              'Use eager final locals and a single return. Check early exits separately.',
            );
          }
          locals[local.key] = local.value;
        }
        returned = expression;
      }
    }
    if (returned == null) unsupported(body.offset, 'Expected a returned list.');
    _references[_input!] = null;
    for (final name in locals.keys) {
      _references[name] = null;
    }
    Expression resolve(Expression e) {
      final visited = <String>{};
      while (e is SimpleIdentifier && locals.containsKey(e.name)) {
        if (!visited.add(e.name)) unsupported(e.offset, 'Cyclic list alias.');
        _references[e.name] = e;
        e = locals[e.name]!;
      }
      return e;
    }

    final result = resolve(returned);
    final expand = _call(_call(result, 'toList')?.target, 'expand');
    if (expand != null && expand.target is ListLiteral) {
      final f = _callback(expand, 1);
      if (!_named(_returned(f), _parameter(f, 0))) {
        unsupported(expand.offset, 'Flatten each returned group unchanged.');
      }
      return [
        for (final e in (expand.target as ListLiteral).elements)
          if (e is Expression)
            resolve(e)
          else
            unsupported(e.offset, 'List all returned groups explicitly.'),
      ];
    }
    if (result is ListLiteral) {
      return [
        for (final e in result.elements)
          if (e is SpreadElement && !e.isNullAware)
            resolve(e.expression)
          else
            unsupported(e.offset, 'Use unconditional list spreads.'),
      ];
    }
    return [result];
  }

  bool _trace(Expression output, String type, Clause clause) {
    final chain = <MethodInvocation>[];
    Expression? cursor = output;
    while (cursor is MethodInvocation &&
        !cursor.isNullAware &&
        !cursor.isCascaded) {
      chain.add(cursor);
      cursor = cursor.target;
      // Dart's Iterable.nonNulls can discard only null results. We check
      // every alternative of the selected mapper for a direct output call.
      if (chain.length == 1 &&
          chain.first.methodName.name == 'toList' &&
          cursor is PropertyAccess &&
          !cursor.isNullAware &&
          cursor.propertyName.name == 'nonNulls' &&
          cursor.target is MethodInvocation &&
          (cursor.target! as MethodInvocation).methodName.name == 'map') {
        cursor = cursor.target;
      }
    }
    if (!_named(cursor, _input!) || chain.isEmpty) {
      unsupported(output.offset, 'Trace each list from $_input directly.');
    }
    _receivers.add(cursor!);
    final first = chain.removeLast();
    String? selected;
    final Expression mapper;
    switch (first.methodName.name) {
      case 'whereType':
        selected = _filter(first);
        if (!_selected(type, selected)) return false;
        if (chain.isEmpty) unsupported(first.offset, 'Missing mapper.');
        mapper = _map(chain.removeLast());
      case 'map' || 'mapNotNull':
        mapper = _map(first);
      default:
        final route = _adapter(first);
        selected = route.filter;
        if (!_selected(type, selected)) return false;
        mapper = route.mapper;
    }
    if (chain.isNotEmpty && chain.last.methodName.name == 'toList') {
      chain.removeLast();
    }
    if (chain.isNotEmpty) {
      unsupported(
        output.offset,
        '$type is transformed again after mapping. Return it directly.',
      );
    }
    _verifyMapper(mapper, selected ?? _base!, clause);
    return true;
  }

  String _filter(MethodInvocation filter) {
    final type = filter.typeArguments?.arguments.singleOrNull;
    if (filter.methodName.name != 'whereType' ||
        filter.argumentList.arguments.isNotEmpty ||
        type == null ||
        filter.isNullAware ||
        filter.isCascaded) {
      unsupported(filter.offset, 'Use a direct whereType<T>() selection.');
    }
    return type.toSource();
  }

  bool _selected(String type, String filter) {
    if (!_types.containsKey(filter)) {
      unsupported(
        node.offset,
        'Cannot establish the relationship between $filter and $_base.',
      );
    }
    if (_types[filter]!.contains(type) && type != filter) {
      unsupported(
        node.offset,
        'Specify a concrete case instead of the parent $type.',
      );
    }
    return _types[type]!.contains(filter);
  }

  Expression _map(MethodInvocation map) {
    final arg = map.argumentList.arguments.singleOrNull;
    if (!{'map', 'mapNotNull'}.contains(map.methodName.name) ||
        map.isNullAware ||
        map.isCascaded ||
        arg == null ||
        arg is NamedArgument) {
      unsupported(
        map.offset,
        'Use map or mapNotNull without an intermediate filter.',
      );
    }
    return arg.argumentExpression;
  }

  /// Recognize a typed collection extension, including a wrapper around a
  /// generic map helper. Verify both the type argument and the callback's
  /// first argument before substituting the supplied mapper.
  ({String filter, Expression mapper}) _adapter(MethodInvocation call) {
    final actual = call.typeArguments?.arguments.singleOrNull;
    final methodName = call.methodName.name;
    final candidates = [
      for (final unit in _models._units(methodName))
        for (final ext in unit.declarations.whereType<ExtensionDeclaration>())
          if (ext.onClause?.extendedType case NamedType(:final name)
              when {'Iterable', 'List'}.contains(name.lexeme))
            for (final method
                in ext.body.members.whereType<MethodDeclaration>())
              if (!method.isStatic && method.name.lexeme == methodName) method,
    ];
    final wrapper = candidates.singleOrNull;
    final param = wrapper?.typeParameters?.typeParameters.singleOrNull;
    if (actual == null || wrapper == null || param == null) {
      unsupported(
        call.offset,
        'Cannot follow $methodName. Use one typed collection extension or a direct map.',
      );
    }
    final projected = directReturn(wrapper.body);
    Expression? step = projected;
    MethodInvocation? forwarded;
    FormalParameterList? helperParams;
    String variable = param.name.lexeme;
    if (projected is MethodInvocation &&
        projected.target == null &&
        projected.methodName.name.startsWith('_')) {
      final owner = wrapper.parent! as ClassBody;
      final helper = owner.members
          .whereType<MethodDeclaration>()
          .where(
            (m) => !m.isStatic && m.name.lexeme == projected.methodName.name,
          )
          .singleOrNull;
      final names = helper?.typeParameters?.typeParameters;
      final supplied = projected.typeArguments?.arguments;
      if (helper == null ||
          names == null ||
          supplied == null ||
          names.isEmpty ||
          names.length != supplied.length ||
          supplied.first.toSource() != variable) {
        unsupported(
          call.offset,
          'Forward the selected type to the first helper type parameter.',
        );
      }
      variable = names.first.name.lexeme;
      helperParams = helper.parameters;
      step = directReturn(helper.body);
      forwarded = projected;
    }
    if (step is MethodInvocation && step.methodName.name == 'toList') {
      step = step.target;
    }
    if (step is! MethodInvocation || step.target is! MethodInvocation) {
      unsupported(
        call.offset,
        '$methodName must return a typed filter followed by a map.',
      );
    }
    final filter = step.target! as MethodInvocation;
    if ((filter.target != null && filter.target is! ThisExpression) ||
        _filter(filter) != variable) {
      unsupported(
        call.offset,
        '$methodName must filter the original receiver by $variable.',
      );
    }
    var mapper = _map(step);
    if (forwarded != null) {
      final cb = _callback(step, 1);
      final applied = _callbackResult(cb);
      if (applied is! MethodInvocation ||
          applied.target != null ||
          applied.argumentList.arguments.isEmpty ||
          applied.argumentList.arguments.first is NamedArgument ||
          !_named(
            applied.argumentList.arguments.first.argumentExpression,
            _parameter(cb, 0),
          )) {
        unsupported(
          call.offset,
          '$methodName must pass the selected item first to the mapping callback.',
        );
      }
      final callback = applied.methodName.name;
      final bound = forwarded.argumentList.arguments
          .whereType<NamedArgument>()
          .where((arg) => arg.name.lexeme == callback)
          .singleOrNull;
      final parameter = helperParams?.parameters
          .where((p) => p.isNamed && p.name?.lexeme == callback)
          .singleOrNull;
      if (bound == null || parameter == null) {
        unsupported(
          call.offset,
          '$methodName must supply the $callback callback.',
        );
      }
      mapper = bound.argumentExpression;
    }
    return (filter: actual.toSource(), mapper: mapper);
  }

  Expression _callbackResult(FunctionExpression cb) {
    final body = cb.body;
    if (body is BlockFunctionBody) {
      final statements = body.block.statements;
      if (statements.lastOrNull case ReturnStatement(
        expression: final Expression e,
      )) {
        for (final s in statements.take(statements.length - 1)) {
          if (_local(s) == null) {
            unsupported(
              s.offset,
              'Only eager final locals can precede a callback return.',
            );
          }
        }
        return e;
      }
    }
    return _returned(cb);
  }

  void _verifyMapper(Expression mapper, String selected, Clause clause) {
    if (mapper is SimpleIdentifier) {
      _function(mapper, clause);
      return;
    }
    if (mapper is! FunctionExpression ||
        mapper.body.isAsynchronous ||
        mapper.body.isGenerator ||
        mapper.parameters?.parameters.firstOrNull?.name == null) {
      unsupported(
        mapper.offset,
        'Use an inline callback or a top-level function.',
      );
    }
    final row = _parameter(mapper, 0);
    final value = _returned(mapper);
    if (value is SwitchExpression && _named(value.expression, row)) {
      _checkMapper(node, name, clause, mapper.parameters, mapper.body);
      return;
    }
    if (value is! MethodInvocation || value.isCascaded || value.isNullAware) {
      unsupported(
        value.offset,
        'Map the selected item with a switch or a direct mapper call.',
      );
    }
    if (value.target == null &&
        value.argumentList.arguments.length == 1 &&
        _named(value.argumentList.arguments.first.argumentExpression, row)) {
      _function(value.methodName, clause);
      return;
    }
    if (!_named(value.target, row)) {
      unsupported(value.offset, 'Invoke the converter on $row.');
    }
    final method = value.methodName.name;
    final candidates = [
      for (final unit in _models._units(method))
        for (final d in unit.declarations)
          if (switch (d) {
            ExtensionDeclaration() => _types[selected]!.contains(
              d.onClause?.extendedType.toSource(),
            ),
            ClassDeclaration() => _types[selected]!.contains(
              d.namePart.typeName.lexeme,
            ),
            _ => false,
          })
            for (final m
                in (d is ExtensionDeclaration
                        ? d.body
                        : (d as ClassDeclaration).body)
                    .members
                    .whereType<MethodDeclaration>())
              if (!m.isStatic && m.name.lexeme == method) m,
    ];
    final found = candidates.singleOrNull;
    final target = found == null ? null : directReturn(found.body);
    if (found == null ||
        target is! SwitchExpression ||
        target.expression is! ThisExpression) {
      unsupported(
        value.offset,
        'Expected one $method mapper switching on this in a direct import or this file.',
      );
    }
    _checkMapper(found, method, clause, found.parameters, found.body);
  }

  void _function(SimpleIdentifier identifier, Clause clause) {
    final symbol = identifier.name;
    final match = _models
        ._units(symbol)
        .expand((unit) => unit.declarations.whereType<FunctionDeclaration>())
        .where((f) => f.name.lexeme == symbol)
        .singleOrNull;
    final f = match?.functionExpression;
    final argument = f?.parameters?.parameters.singleOrNull?.name?.lexeme;
    final target = f == null ? null : directReturn(f.body);
    if (match == null ||
        f == null ||
        argument == null ||
        target is! SwitchExpression ||
        !_named(target.expression, argument)) {
      unsupported(
        identifier.offset,
        'Use a top-level $symbol switching directly on its input.',
      );
    }
    _checkMapper(match, symbol, clause, f.parameters, f.body);
  }

  void _checkMapper(
    AnnotatedNode mapper,
    String method,
    Clause clause,
    FormalParameterList? parameters,
    FunctionBody body,
  ) {
    try {
      checkMapping(mapper, method, clause, parameters, body);
      // Earlier guards on a supertype can silently intercept an item
      // even with a perfectly formed arm for the requested case.
      final type = readCase(clause).type;
      final selection = directReturn(body) as SwitchExpression;
      for (final arm in selection.cases) {
        final pattern = arm.guardedPattern.pattern;
        if (pattern is ObjectPattern) {
          final other = pattern.type.toSource();
          if (other == type) break;
          if (_types.containsKey(other) &&
              !_types[type]!.contains(other) &&
              !_types[other]!.contains(type)) {
            continue;
          }
        }
        unsupported(arm.offset, 'An earlier pattern may intercept $type.');
      }
    } on Problem catch (issue) {
      final unit = mapper.root as CompilationUnit;
      final uri = _models._cache.entries
          .where((e) => identical(e.value, unit))
          .firstOrNull
          ?.key;
      if (uri == null ||
          issue.offset < body.offset ||
          issue.offset >= body.end) {
        rethrow;
      }
      final position = unit.lineInfo.getLocation(issue.offset);
      throw Problem(
        node.offset,
        issue.code,
        '$uri:${position.lineNumber}:${position.columnNumber} ${issue.message}',
      );
    }
  }
}
