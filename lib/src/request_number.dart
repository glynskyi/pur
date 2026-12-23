part of 'transformer.dart';

/// Accept a single private, monotonically increasing field per scope. Track
/// uses by token offset so declarations, shadows and resets in sibling methods
/// cannot be mistaken for the same counter or an approved increment.
final class _Requests(final ClassDeclaration node) {
  String? _field;
  final _uses = <int>{};

  _Request? find(FunctionBody body) {
    if (body is! BlockFunctionBody) return null;
    _Request? request;
    for (final s
        in body.block.statements.whereType<VariableDeclarationStatement>()) {
      final variables = s.variables;
      final v = variables.variables.singleOrNull;
      if (v == null ||
          !variables.isFinal ||
          variables.isLate ||
          !{null, 'int'}.contains(variables.type?.toSource())) {
        continue;
      }
      if (v.initializer
          case PrefixExpression(
            :final operator,
            operand: SimpleIdentifier field,
          )
          when operator.lexeme == '++' && field.name.startsWith('_')) {
        _field ??= field.name;
        if (_field != field.name || request != null || v.name.lexeme == '_') {
          unsupported(
            v.offset,
            'Increment the same private int once per request in every handler.',
          );
        }
        _uses.add(field.offset);
        request = _Request(s, v.name.lexeme, field.name, _uses);
        request.localUses.add(v.name.offset);
      }
    }
    return request;
  }

  void check() {
    final field = _field;
    if (field == null) return;
    for (final m in node.body.members.whereType<FieldDeclaration>()) {
      final variables = m.fields;
      if (m.isStatic ||
          variables.isFinal ||
          variables.isLate ||
          variables.type?.toSource() != 'int') {
        continue;
      }
      for (final v in variables.variables) {
        if (v.name.lexeme == field && v.initializer is IntegerLiteral) {
          _uses.add(v.name.offset);
          _onlyUses(node, field, _uses);
          return;
        }
      }
    }
    unsupported(
      node.offset,
      'Declare an instance field such as int $field = 0.',
    );
  }
}

final class _Request(
  final VariableDeclarationStatement declaration,
  final String local,
  final String field,
  final Set<int> fieldUses,
) {
  final localUses = <int>{};

  /// True for a current-only then branch, false for a stale-only then branch.
  bool? matches(Expression e) {
    if (e is! BinaryExpression || !{'==', '!='}.contains(e.operator.lexeme)) {
      return null;
    }
    final left = e.leftOperand, right = e.rightOperand;
    if (left is! SimpleIdentifier || right is! SimpleIdentifier) return null;
    if (left.name == local && right.name == field) {
      localUses.add(left.offset);
      fieldUses.add(right.offset);
    } else if (right.name == local && left.name == field) {
      localUses.add(right.offset);
      fieldUses.add(left.offset);
    } else {
      return null;
    }
    return e.operator.lexeme == '==';
  }
}

void _onlyUses(AstNode node, String name, Set<int> allowed) {
  final first = node is AnnotatedNode
      ? node.firstTokenAfterCommentAndMetadata
      : node.beginToken;
  for (var t = first; ;) {
    if (t.lexeme == name && !allowed.contains(t.offset)) {
      unsupported(
        t.offset,
        'Keep $name dedicated to the request number. Use final id = ++_revision and compare id directly with _revision.',
      );
    }
    if (t.end >= node.end) break;
    final next = t.next;
    if (next == null || t.isEof) {
      unsupported(node.offset, 'Cannot check all uses of $name.');
    }
    t = next;
  }
}
