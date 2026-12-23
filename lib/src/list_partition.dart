part of 'collections.dart';

final enumIteration = RegExp(r'^([a-zA-Z_$][\w$]*)\.values(?:\.reversed)?$');

extension on _Models {
  /// Use the declared direct variants of a sealed data family. Refuse an
  /// incomplete library or a hierarchy with overlapping implementation edges.
  Set<String> variants(String type) {
    final base = _find<ClassDeclaration>(type);
    final library = base.root as CompilationUnit;
    final classes = library.declarations.whereType<ClassDeclaration>();
    final variants = {
      for (final c in classes)
        if (c.extendsClause?.superclass.toSource() == type)
          c.namePart.typeName.lexeme,
    };
    if (base.sealedKeyword == null ||
        variants.isEmpty ||
        library.directives.whereType<PartDirective>().isNotEmpty ||
        library.declarations.any(
          (d) =>
              d is ClassTypeAlias ||
              d is MixinDeclaration ||
              d is GenericTypeAlias,
        )) {
      unsupported(
        node.offset,
        'Use a sealed class with direct variants in a single file.',
      );
    }
    for (final declaration in library.declarations) {
      final interfaces = switch (declaration) {
        ClassDeclaration(:final implementsClause) ||
        EnumDeclaration(
          :final implementsClause,
        ) => implementsClause?.interfaces,
        _ => null,
      };
      if (interfaces != null &&
          interfaces.any(
            (i) => i.name.lexeme == type || variants.contains(i.name.lexeme),
          )) {
        unsupported(node.offset, '$type variants must be disjoint subclasses.');
      }
    }
    return variants;
  }
}

/// Each selected variant is paired with the enum constant from its own arm.
typedef _Partition = ({
  String owner,
  String key,
  Expression item,
  Map<String, ({String member, int offset})> arms,
});

extension on ListProof {
  /// Every member of the input contributes once iff the enum iteration
  /// selects every disjoint variant exactly once.
  void _partition(MethodInvocation map, _Sum input, String field) {
    final target = map.target?.toSource() ?? '';
    final match = enumIteration.firstMatch(target);
    if (match == null) {
      unsupported(
        map.offset,
        'Iterate all enum values, optionally in reverse.',
      );
    }
    final type = match[1]!;
    final keys = {
      for (final k in _models._find<EnumDeclaration>(type).body.constants)
        k.name.lexeme,
    };
    final variants = _models.variants(_inputType(input.list, map.offset));
    final callback = _callback(map, 1);
    final key = _parameter(callback, 0);
    final block = callback.body;
    if (block is! BlockFunctionBody ||
        block.block.statements.length != 2 ||
        key == input.list) {
      unsupported(
        callback.offset,
        'Select a group with a switch, then return its summary.',
      );
    }
    final local = _local(block.block.statements.first);
    final end = block.block.statements.last;
    if (local == null ||
        local.value is! SwitchExpression ||
        local.key == input.list ||
        local.key == key ||
        end is! ReturnStatement ||
        end.expression == null) {
      unsupported(
        callback.offset,
        'Expected an eager final group and a return.',
      );
    }
    final selection = local.value as SwitchExpression;
    if (!_named(selection.expression, key)) {
      unsupported(selection.offset, 'Switch on the current enum member.');
    }
    final arms = <String, ({String member, int offset})>{};
    final hits = <String, int>{};
    for (final arm in selection.cases) {
      final pattern = arm.guardedPattern;
      final member = pattern.pattern.toSource();
      final prefix = member.startsWith('.') ? '.' : '$type.';
      if (pattern.whenClause != null ||
          !member.startsWith(prefix) ||
          !keys.remove(member.substring(prefix.length))) {
        unsupported(
          arm.offset,
          'List each enum member explicitly, without guards.',
        );
      }
      final filter = _call(arm.expression, 'whereType');
      final args = filter?.typeArguments?.arguments;
      if (filter == null ||
          !_named(filter.target, input.list) ||
          filter.argumentList.arguments.isNotEmpty ||
          args == null ||
          args.length != 1) {
        unsupported(
          arm.offset,
          'Each arm must select a variant of ${input.list} with whereType<T>().',
        );
      }
      final variant = args.single.toSource();
      if (!variants.contains(variant)) {
        unsupported(arm.offset, 'Unknown direct variant $variant.');
      }
      arms[variant] = (
        member: member.substring(prefix.length),
        offset: arm.offset,
      );
      hits[variant] = (hits[variant] ?? 0) + 1;
    }
    if (keys.isNotEmpty) {
      _wrong(selection, 'Missing switch arm for ${keys.first}.');
    }
    final bad = [
      for (final v in variants)
        if (hits[v] != 1) '$v × ${hits[v] ?? 0}',
    ];
    if (bad.isNotEmpty) {
      _wrong(selection, 'Expected each variant once. Found ${bad.join(", ")}.');
    }
    var item = end.expression!;
    if (map.methodName.name == 'mapNotNull') {
      if (item is! ConditionalExpression ||
          !_reads(item.condition, local.key, 'isEmpty') ||
          item.thenExpression is! NullLiteral) {
        unsupported(
          item.offset,
          'Only omit an empty group with ${local.key}.isEmpty ? null : ...',
        );
      }
      item = item.elseExpression;
    }
    final value = _amount(item, field);
    if (!_sums(value, local.key, input.fields.single)) {
      _wrong(
        value,
        'Expected exactly one ${input.fields.single} contribution per group member.',
      );
    }
    item.accept(
      _OnlyUses({
        local.key: (value as MethodInvocation).target!,
        input.list: null,
      }),
    );
    _groups = (owner: type, key: key, item: item, arms: arms);
  }

  /// In a grouped sum the right side is a field pattern on the summary,
  /// independent of the order of its constructor parameters.
  void _label(Clause clause) {
    final groups = _groups;
    if (groups == null) {
      throw Problem(
        clause.offset,
        'missing_contract',
        '$name: a group label needs a sum contract over an enum partition.',
      );
    }
    final (:type, :output) = readCase(clause);
    final pattern = parseContractExpression(output);
    if (pattern is! MethodInvocation ||
        pattern.target != null ||
        pattern.typeArguments != null ||
        pattern.argumentList.arguments.singleOrNull is! NamedArgument) {
      throw Problem(
        clause.offset,
        'invalid_contract',
        'Use @ensures case Variant() => Summary(field: .member).',
      );
    }
    final arg = pattern.argumentList.arguments.single as NamedArgument;
    final field = arg.name.lexeme;
    final owner = groups.owner;
    final member = memberOf(arg.argumentExpression, owner);
    final summary = pattern.methodName.name;
    final arm = groups.arms[type];
    if (member == null || !groups.arms.values.any((a) => a.member == member)) {
      throw Problem(
        clause.offset,
        'invalid_contract',
        'Use a member of $owner for $field.',
      );
    }
    if (arm == null) {
      throw Problem(
        clause.offset,
        'mapping_failed',
        '$name: no group selects $type.',
      );
    }
    if (invocationName(groups.item) != summary) {
      throw Problem(
        groups.item.offset,
        'mapping_failed',
        '$name: expected a $summary summary for $type.',
      );
    }
    if (_models._field(summary, field).toSource() != owner) {
      unsupported(
        clause.offset,
        'Expected a final $owner field at $summary.$field.',
      );
    }
    final value = _models.argument(groups.item, field);
    if (!_named(value, groups.key)) {
      throw Problem(
        value.offset,
        'mapping_failed',
        '$name: $summary.$field must store the current $owner directly. Found ${value.toSource()}.',
      );
    }
    if (arm.member != member) {
      throw Problem(
        arm.offset,
        'mapping_failed',
        '$name: expected $type under $owner.$member, found it under $owner.${arm.member}.',
      );
    }
  }
}
