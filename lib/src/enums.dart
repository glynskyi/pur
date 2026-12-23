part of 'proof.dart';

bool _hasType(Object value, String type) => switch (value) {
  Linear() => type == 'int',
  bool() => type == 'bool',
  _EnumValue() => type == value.type,
  _ => false,
};

String? _ownerType(AnnotatedNode node) => switch (node.parent?.parent) {
  EnumDeclaration(:final namePart) => namePart.typeName.lexeme,
  ExtensionDeclaration(:final onClause) => onClause?.extendedType.toSource(),
  _ => null,
};

final class _EnumDomain(final AnnotatedNode node) {
  late final values = {
    for (final e
        in (node.root as CompilationUnit).declarations
            .whereType<EnumDeclaration>())
      e.namePart.typeName.lexeme: [
        for (final c in e.body.constants)
          (type: e.namePart.typeName.lexeme, name: c.name.lexeme),
      ],
  };

  String? get receiver {
    if (node case MethodDeclaration(isStatic: false)) {
      final owner = _ownerType(node);
      if (values.containsKey(owner)) return owner;
    }
    return null;
  }

  Linear index(_EnumValue member) =>
      Linear.number(BigInt.from(values[member.type]!.indexOf(member)));

  Object property(_EnumValue member, String name, int offset) {
    if (name == 'index') return index(member);
    unsupported(offset, 'Unknown enum property ${member.type}.$name.');
  }

  _EnumValue constant(Expression e, int offset) {
    final source = e.toSource();
    final candidates = [
      for (final domain in values.values)
        for (final member in domain)
          if (source == '.${member.name}' ||
              source == '${member.type}.${member.name}')
            member,
    ];
    if (candidates.length != 1) {
      unsupported(
        offset,
        'Unknown or ambiguous enum constant $source. Use a qualified name.',
      );
    }
    return candidates.single;
  }

  Expression arm(SwitchExpression e, _EnumValue subject) {
    for (final arm in e.cases) {
      if (arm.guardedPattern.whenClause != null) {
        unsupported(arm.offset, 'Enum guards are unsupported.');
      }
      if (_matches(arm.guardedPattern.pattern, subject)) return arm.expression;
    }
    unsupported(e.offset, 'Missing case for ${subject.type}.${subject.name}.');
  }

  bool _matches(DartPattern pattern, _EnumValue subject) {
    if (pattern is LogicalOrPattern) {
      return _matches(pattern.leftOperand, subject) ||
          _matches(pattern.rightOperand, subject);
    }
    if (pattern is WildcardPattern && pattern.toSource() == '_') return true;
    final text = pattern.toSource();
    for (final member in values[subject.type]!) {
      if (text == '.${member.name}' ||
          text == '${member.type}.${member.name}') {
        return member == subject;
      }
    }
    unsupported(pattern.offset, 'Expected an enum constant or wildcard.');
  }
}

// A getter produces one concrete integer per member in declaration order.
// Check the relation across members, in addition to each member's own ensures.
final class _Relation(final Clause clause) {
  final seen = <BigInt, String>{};
  void record(_EnumValue member, BigInt result) {
    final id = '${member.type}.${member.name}';
    if (clause.kind == 'unique' && seen.containsKey(result)) {
      throw Problem(
        clause.offset,
        'duplicate_value',
        '${seen[result]} and $id both return $result.',
      );
    }
    if (clause.kind == 'increasing' && seen.isNotEmpty) {
      final previous = seen.entries.last;
      if (previous.key >= result) {
        throw Problem(
          clause.offset,
          'not_increasing',
          '${previous.value}=${previous.key} must be less than $id=$result.',
        );
      }
    }
    seen[result] = id;
  }
}
