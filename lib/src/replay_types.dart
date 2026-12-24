import 'package:analyzer/dart/ast/ast.dart';

/// Both the model and the test writer use int for otherwise opaque elements.
final class ReplayTypes {
  final names = <String>{'int'};

  bool bind(TypeParameterList? types) {
    if (types == null) return true;
    for (final t in types.typeParameters) {
      if (!const {
            null,
            'Object',
            'Object?',
            'num',
            'Comparable<int>',
            'Comparable<Object?>',
          }.contains(t.bound?.toSource()) ||
          !names.add(t.name.lexeme)) {
        return false;
      }
    }
    return true;
  }

  bool sequence(String? type) =>
      names.any((t) => type == 'List<$t>' || type == 'Iterable<$t>');
}
