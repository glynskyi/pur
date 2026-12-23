part of 'collections.dart';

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

extension on ListProof {
  /// Every member of the input contributes once iff the enum iteration
  /// selects every disjoint variant exactly once.
  void _partition(MethodInvocation map, _Sum input, String field) {
    final target = map.target?.toSource() ?? '';
    final match = RegExp(r'^([a-zA-Z_$][\w$]*)\.values(?:\.reversed)?$')
        .firstMatch(target);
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
  }
}
