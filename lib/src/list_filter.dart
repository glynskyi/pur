part of 'collections.dart';

typedef _Endpoint = ({String name, String projection, bool lower});

// A contract describes two sides of the same timestamp. The actual
// predicate can use a different equivalent expression or argument order.
_Endpoint _endpoint(Expression e, String row, int offset) {
  if (e is BinaryExpression &&
      const {'<', '<=', '>', '>='}.contains(e.operator.lexeme)) {
    final less = e.operator.lexeme.startsWith('<');
    for (final (value, limit, lower) in [
      (e.leftOperand, e.rightOperand, !less),
      (e.rightOperand, e.leftOperand, less),
    ]) {
      final path = value.toSource();
      if (limit is SimpleIdentifier &&
          limit.name != row &&
          (path == row || path.startsWith('$row.')) &&
          RegExp('^$callPath\$').hasMatch(path)) {
        return (
          name: limit.name,
          projection: path.substring(row.length),
          lower: lower,
        );
      }
    }
  }
  throw Problem(
    offset,
    'invalid_contract',
    'Compare the timestamp with a named endpoint using <, <=, > or >=.',
  );
}

extension on ListProof {
  void _checkFilter(Clause clause, MethodInvocation pattern) {
    Never invalid() => throw Problem(
      clause.offset,
      'invalid_contract',
      'Use result == rows.where((r) => start <= r.at && r.at < end).',
    );
    final arg = pattern.argumentList.arguments.singleOrNull;
    final predicate = arg?.argumentExpression;
    if (pattern.target is! SimpleIdentifier ||
        pattern.isCascaded ||
        pattern.isNullAware ||
        pattern.typeArguments != null ||
        arg is NamedArgument ||
        predicate is! FunctionExpression ||
        predicate.body is! ExpressionFunctionBody ||
        predicate.body.isAsynchronous ||
        predicate.typeParameters != null) {
      invalid();
    }
    final row = predicate.parameters?.parameters.singleOrNull;
    final label = row?.name?.lexeme;
    final expected = directReturn(predicate.body);
    if (row == null ||
        !row.isRequiredPositional ||
        label == null ||
        label == '_' ||
        expected is! BinaryExpression ||
        expected.operator.lexeme != '&&') {
      invalid();
    }
    final a = _endpoint(expected.leftOperand, label, clause.offset);
    final b = _endpoint(expected.rightOperand, label, clause.offset);
    if (a.lower == b.lower ||
        a.projection != b.projection ||
        a.name == b.name) {
      invalid();
    }
    final (start, end) = a.lower ? (a.name, b.name) : (b.name, a.name);
    final source = pattern.target!.toSource();
    final bindings = <String, String>{};
    final visible = <String>{};
    String? element;
    void bind(String key, TypeAnnotation? type) {
      if (!visible.add(key)) return;
      if (key == source) element = _elementType(type);
      if (type != null && {'DateTime', 'Jiffy'}.contains(type.toSource())) {
        bindings[key] = type.toSource();
      }
    }

    for (final p in parameters?.parameters ?? <FormalParameter>[]) {
      if (p.name != null && p.functionTypedSuffix == null) {
        bind(p.name!.lexeme, p.type);
      }
    }
    if (node case MethodDeclaration(isStatic: false)) {
      final owner = node.parent?.parent;
      if (owner is ClassDeclaration) {
        if (owner.namePart case PrimaryConstructorDeclaration(
          :final formalParameters,
        )) {
          for (final p in formalParameters.parameters) {
            if (p.isFinal &&
                p.name != null &&
                p.functionTypedSuffix == null &&
                p is! SuperFormalParameter) {
              bind(p.name!.lexeme, p.type);
            }
          }
        }
        for (final field in owner.body.members.whereType<FieldDeclaration>()) {
          if (field.isStatic || !field.fields.isFinal || field.fields.isLate) {
            continue;
          }
          for (final v in field.fields.variables) {
            bind(v.name.lexeme, field.fields.type);
          }
        }
      }
    }
    final item = element;
    if (source == 'result' || item == null) {
      unsupported(
        clause.offset,
        '$name: declare a List parameter or final field named $source.',
      );
    }

    final returned = _filterReturn(bindings, source);
    final list = _call(returned, 'toList');
    final where = _call(list?.target, 'where');
    if (list == null ||
        list.typeArguments != null ||
        !_materializes(list) ||
        where == null ||
        where.typeArguments != null ||
        !_named(where.target, source) ||
        where.argumentList.arguments.firstOrNull is NamedArgument) {
      unsupported(
        returned.offset,
        '$name: return $source.where(...).toList() directly.',
      );
    }
    body.accept(_OnlyUses({source: where.target!}));
    final callback = _callback(where, 1);
    final actualRow = _parameter(callback, 0);
    if (actualRow == '_' ||
        actualRow == start ||
        actualRow == end ||
        actualRow == source ||
        label == source) {
      unsupported(
        callback.offset,
        'Use distinct names for the row, list and endpoints.',
      );
    }
    final kind = _timeType(item, a.projection, clause.offset);
    if (bindings[start] != kind || bindings[end] != kind) {
      unsupported(
        clause.offset,
        '$name: $start and $end must be $kind endpoints.',
      );
    }
    Proof(node, name, decisions).checkWindow(
      clause: clause,
      kind: kind,
      lower: start,
      upper: end,
      actual: _returned(callback),
      actualKey: '$actualRow${a.projection}',
      expected: expected,
      expectedKey: '$label${a.projection}',
    );
  }

  Expression _filterReturn(Map<String, String> bindings, String source) {
    final direct = directReturn(body);
    if (direct != null) return direct;
    if (body case BlockFunctionBody(:final block)) {
      if (block.statements.lastOrNull case ReturnStatement(
        expression: final Expression value,
      )) {
        for (final stmt in block.statements.take(block.statements.length - 1)) {
          final local = _local(stmt);
          if (local == null ||
              local.key == source ||
              bindings.containsKey(local.key)) {
            unsupported(
              stmt.offset,
              'Only fresh final time bounds may precede the filter.',
            );
          }
          final type = _boundType(local.value);
          if (type == null) {
            unsupported(
              stmt.offset,
              'Use a DateTime constructor or Jiffy calendar boundary.',
            );
          }
          bindings[local.key] = type;
        }
        return value;
      }
    }
    unsupported(body.offset, '$name: expected a direct list filter.');
  }

  String _timeType(String item, String suffix, int offset) {
    final path = suffix.split('.').skip(1).toList();
    String? kind = item;
    if (path.isNotEmpty) kind = _models._field(item, path.first).toSource();
    if (path.length == 2 && kind == 'DateTime' && _jiffyGetter(path.last)) {
      kind = 'Jiffy';
    } else if (path.length > 1) {
      unsupported(
        offset,
        'Use one final time field or its Jiffy epoch projection.',
      );
    }
    if (kind == 'DateTime') return kind;
    if (kind == 'Jiffy' &&
        directImports(node.root as CompilationUnit)
            .any((i) => i.uri.stringValue == 'package:jiffy/jiffy.dart')) {
      return kind;
    }
    unsupported(
      offset,
      '$name: use a DateTime or directly imported Jiffy timestamp.',
    );
  }

  // This is a separate symbolic instant. The getter may lose precision,
  // so never equate it with the original DateTime field.
  bool _jiffyGetter(String property) {
    final methods = [
      for (final d
          in (node.root as CompilationUnit).declarations
              .whereType<ExtensionDeclaration>())
        if (d.onClause?.extendedType.toSource() == 'DateTime')
          for (final m in d.body.members.whereType<MethodDeclaration>())
            if (m.isGetter &&
                !m.isStatic &&
                m.name.lexeme == property &&
                m.returnType?.toSource() == 'Jiffy')
              m,
    ];
    final getter = methods.singleOrNull;
    if (getter == null) return false;
    final expression = directReturn(getter.body);
    return const {
      '.parseFromMillisecondsSinceEpoch(millisecondsSinceEpoch)',
      'Jiffy.parseFromMillisecondsSinceEpoch(millisecondsSinceEpoch)',
      '.parseFromDateTime(this)',
      'Jiffy.parseFromDateTime(this)',
    }.contains(expression?.toSource());
  }
}

bool _materializes(MethodInvocation call) {
  final args = call.argumentList.arguments;
  final arg = args.singleOrNull;
  return args.isEmpty ||
      arg is NamedArgument &&
          arg.name.lexeme == 'growable' &&
          arg.argumentExpression is BooleanLiteral;
}

// Calendar operations construct the endpoints, not the proof. Quantifying
// them independently also covers an empty, short or reversed window.
String? _boundType(Expression value) {
  if (const {
    'DateTime',
    'DateTime.now',
    'DateTime.utc',
    'DateTime.fromMillisecondsSinceEpoch',
    'DateTime.fromMicrosecondsSinceEpoch',
  }.contains(invocationName(value))) {
    return 'DateTime';
  }
  Expression? cursor = value;
  while (cursor is MethodInvocation &&
      !cursor.isCascaded &&
      !cursor.isNullAware &&
      const {
        'startOf',
        'endOf',
        'add',
        'subtract',
      }.contains(cursor.methodName.name)) {
    cursor = cursor.target;
  }
  return invocationName(cursor) == 'Jiffy.now' ? 'Jiffy' : null;
}
