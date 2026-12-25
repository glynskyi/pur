part of 'collections.dart';

String? _elementType(TypeAnnotation? type) {
  if (type is! NamedType ||
      type.importPrefix != null ||
      type.question != null ||
      type.name.lexeme != 'List') {
    return null;
  }
  final args = type.typeArguments?.arguments;
  if (args == null || args.length != 1) return null;
  final element = args.single;
  return element is NamedType &&
          element.typeArguments == null &&
          element.question == null &&
          element.importPrefix == null
      ? element.name.lexeme
      : null;
}

/// Reuse the same typed field lookup for indexed loop assertions.
String Function(String, String) loopFields(
  AnnotatedNode node,
  Map<String, String> imports,
) {
  final models = _Models(node, imports);
  return (type, field) => models._field(type, field).toSource();
}

String? loopElementType(TypeAnnotation? type) => _elementType(type);

// Share model resolution with the sorting verifier. A key projection must
// have the same type and mutability checks as an integer total.
void requireIntegerField(
  AnnotatedNode node,
  Map<String, String> imports,
  String type,
  String field,
) => _Models(node, imports).requireInt(type, field);

/// Read only declarations that participate in the collection calculation.
/// Imported source offsets must never be reported against the caller's file.
final class _Models(
  final AnnotatedNode node,
  final Map<String, String> imports,
) {
  // Read only libraries that can declare the requested symbol. A repository
  // can also import many large generated clients. Cache parsed units by URI.
  final _cache = <String, CompilationUnit>{};

  Iterable<CompilationUnit> _units(String symbol) sync* {
    final main = node.root as CompilationUnit;
    yield main;
    for (final d in directImports(main)) {
      final uri = d.uri.stringValue;
      final source = imports[uri];
      if (uri == null || source == null || !source.contains(symbol)) continue;
      yield _cache.putIfAbsent(uri, () {
        final parsed = parseString(content: source, throwIfDiagnostics: false);
        if (parsed.errors.isNotEmpty) {
          unsupported(d.offset, 'Cannot read declarations from $uri.');
        }
        return parsed.unit;
      });
    }
  }

  T _find<T extends CompilationUnitMember>(String name) {
    final choices = [
      for (final unit in _units(name))
        for (final d in unit.declarations.whereType<T>())
          if (switch (d) {
            ClassDeclaration() => d.namePart.typeName.lexeme == name,
            EnumDeclaration() => d.namePart.typeName.lexeme == name,
            _ => false,
          })
            d,
    ];
    if (choices.length != 1) {
      unsupported(
        node.offset,
        'Expected one declaration of $name in this file or a direct local import.',
      );
    }
    return choices.single;
  }

  TypeAnnotation _field(String type, String field, [Set<String>? seen]) {
    final owner = _find<ClassDeclaration>(type);
    final visited = seen ?? <String>{};
    if (!visited.add(type)) {
      unsupported(node.offset, 'Cyclic model declaration.');
    }
    if (owner.namePart case PrimaryConstructorDeclaration(
      :final formalParameters,
    )) {
      for (final p in formalParameters.parameters) {
        if (p.name?.lexeme == field &&
            p.isFinal &&
            p.type != null &&
            p is! SuperFormalParameter) {
          return p.type!;
        }
      }
    }
    for (final member in owner.body.members.whereType<FieldDeclaration>()) {
      if (!member.isStatic &&
          member.fields.isFinal &&
          member.fields.type != null &&
          member.fields.variables.any((v) => v.name.lexeme == field)) {
        return member.fields.type!;
      }
    }
    final parent = owner.extendsClause?.superclass.toSource();
    if (parent != null) return _field(parent, field, visited);
    unsupported(node.offset, 'Use a final typed $type.$field field.');
  }

  void requireInt(String type, String field) {
    if (_field(type, field).toSource() != 'int') {
      unsupported(node.offset, 'Expected a final int for $type.$field.');
    }
  }

  /// Follow the actual positional or named argument into a stored field.
  /// Constructor names alone do not tell us which argument holds the total.
  Expression argument(Expression made, String field) {
    final type = invocationName(made);
    if (type == null) {
      unsupported(made.offset, 'Construct the result item directly.');
    }
    final owner = _find<ClassDeclaration>(type);
    final primary = owner.namePart;
    final args = switch (made) {
      MethodInvocation(:final argumentList) ||
      InstanceCreationExpression(:final argumentList) => argumentList.arguments,
      _ => null,
    };
    if (args == null) unsupported(made.offset, 'Construct $type directly.');
    final List<FormalParameter> params;
    if (primary is PrimaryConstructorDeclaration &&
        primary.constructorName == null &&
        primary.body == null) {
      params = primary.formalParameters.parameters;
    } else {
      final ctors = owner.body.members
          .whereType<ConstructorDeclaration>()
          .where(
            (c) =>
                c.name == null &&
                c.factoryKeyword == null &&
                c.externalKeyword == null &&
                c.initializers.isEmpty &&
                c.body is EmptyFunctionBody,
          );
      if (ctors.length != 1) {
        unsupported(
          made.offset,
          'Use a primary constructor or direct field formals for $type.',
        );
      }
      params = ctors.single.parameters.parameters;
    }
    final position = params.indexWhere((p) => p.name?.lexeme == field);
    if (position < 0) {
      unsupported(made.offset, '$type must initialize $field directly.');
    }
    final param = params[position];
    if (param is SuperFormalParameter) {
      final parent = owner.extendsClause?.superclass.toSource();
      if (parent == null) {
        unsupported(made.offset, 'Missing superclass for $type.');
      }
      final base = _find<ClassDeclaration>(parent).namePart;
      if (base is! PrimaryConstructorDeclaration) {
        unsupported(made.offset, 'Expected a primary constructor for $parent.');
      }
      final forwarded = params
          .take(position)
          .whereType<SuperFormalParameter>()
          .length;
      final baseParams = base.formalParameters.parameters;
      if (param.isNamed
          ? !baseParams.any(
              (p) => p.isNamed && p.name?.lexeme == field && p.isFinal,
            )
          : forwarded >= baseParams.length ||
                !baseParams[forwarded].isPositional ||
                baseParams[forwarded].name?.lexeme != field ||
                !baseParams[forwarded].isFinal) {
        unsupported(
          made.offset,
          'Cannot establish forwarding of $type.$field.',
        );
      }
    } else if (param is! FieldFormalParameter &&
        (primary is! PrimaryConstructorDeclaration || !param.isFinal)) {
      unsupported(made.offset, 'Use a final field for $type.$field.');
    }
    if (param.isNamed) {
      for (final a in args.whereType<NamedArgument>()) {
        if (a.name.lexeme == field) return a.argumentExpression;
      }
    } else if (position < args.length && args[position] is! NamedArgument) {
      return args[position].argumentExpression;
    }
    unsupported(made.offset, 'Pass $type.$field explicitly.');
  }
}
