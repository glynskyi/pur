import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';

import 'clause.dart';
import 'invariants/verifier.dart' show LoopRules, readLoopRules;
import 'translation.dart';

/// Looks up a previously discharged domain law for this exact input.
/// The provider is trusted. It must check the source, dependencies and
/// instantiated proof obligations before returning a [LawBinding].
/// Pur never loads project code from a directive or lock file.
typedef LawProver = LawBinding? Function(
  String path,
  String name,
  String source,
);

/// An explicit loop in a project proof. The patterns bind to scanner
/// comments on [loop], in order. The prover must show initiation,
/// preservation, the exit case and strict decrease of a bounded measure.
final class LoopLaw {
  const LoopLaw(this.loop, {required this.invariants, required this.decreases});

  final Statement loop;
  final List<String> invariants;
  final String decreases;
}

/// A parsed instance of a project theorem. Matching only binds parameters.
/// The project prover must still discharge the theorem for the Dart body.
final class LawBinding {
  LawBinding._(
    AnnotatedNode node,
    this.offset,
    this.text,
    Map<String, String> values, [
    this._loops = const {},
  ]) : values = Map.unmodifiable(values),
       _scope = declarationScope(node),
       _declaration = [for (final t in _tokens(node)) t.lexeme];

  final LoopRules _loops;
  final String _scope;
  final List<String> _declaration;

  bool _matches(AnnotatedNode node, LoopRules actual) {
    if (_loops.isNotEmpty) {
      if (_loops.length != actual.length) return false;
      for (final MapEntry(key: offset, value: clauses) in _loops.entries) {
        final current = actual[offset];
        if (current == null || current.length != clauses.length) return false;
        for (final (i, rule) in clauses.indexed) {
          if (rule.kind != current[i].kind ||
              rule.text != current[i].text ||
              rule.offset != current[i].offset) {
            return false;
          }
        }
      }
    }
    if (_scope != declarationScope(node)) return false;
    var i = 0;
    for (final t in _tokens(node)) {
      if (i == _declaration.length || _declaration[i++] != t.lexeme) {
        return false;
      }
    }
    return i == _declaration.length;
  }

  /// Offset of the attached comment, relative to its compilation unit.
  final int offset;

  /// Complete specification, including any continuation lines.
  final String text;

  /// Values selected by the comment, keyed by parameter name.
  final Map<String, String> values;

  /// Match one attached law against a Dart expression, with finite choices
  /// for tokens or qualified names. All occurrences of a parameter must agree.
  /// The scanner distinguishes separate tokens even where whitespace is legal.
  /// Unbound operands, partial matches and extra clauses are rejected.
  /// If [loops] is given, cover every annotated loop in this declaration.
  /// Otherwise the ordinary invariant verifier is still required.
  static LawBinding bind(
    AnnotatedNode declaration,
    String pattern, {
    Map<String, Set<String>> parameters = const {},
    List<LoopLaw> loops = const [],
  }) {
    final laws = headerClauses(declaration).where((c) => c.kind == 'law');
    final clause = laws.singleOrNull;
    if (clause == null) {
      throw const FormatException('Expected exactly one attached /// @law.');
    }
    final found = <String, String>{};
    void match(Clause clause, String pattern) {
      final actual = _expression(clause.text);
      final expected = _expression(pattern);

      final tokens = [for (final t in _tokens(actual)) t.lexeme];
      var at = 0;
      Never mismatch() => throw FormatException(
        'Expected $pattern${parameters.isEmpty ? "" : " with $parameters"}, found ${clause.text}.',
      );
      for (final token in _tokens(expected)) {
        final key = token.lexeme;
        final options = parameters[key];
        if (options == null) {
          if (at >= tokens.length || tokens[at++] != key) mismatch();
          continue;
        }
        if (!token.isIdentifier) mismatch();
        // Only a token or a dotted name can fill a slot. No operator can
        // change the grouping of the surrounding expression.
        String? match;
        var end = at;
        for (final option in options) {
          if (!RegExp(r'^(?:\d+|[a-zA-Z_$][\w$]*(?:\.[a-zA-Z_$][\w$]*)*)$')
              .hasMatch(option)) {
            throw FormatException('Invalid law parameter choice "$option".');
          }
          final parts = option.split('.');
          var i = at;
          var ok = true;
          for (final (j, part) in parts.indexed) {
            if ((j != 0 && (i >= tokens.length || tokens[i++] != '.')) ||
                i >= tokens.length ||
                tokens[i++] != part) {
              ok = false;
              break;
            }
          }
          if (!ok) continue;
          if (match != null) mismatch();
          match = option;
          end = i;
        }
        if (match == null || (found[key] != null && found[key] != match)) {
          mismatch();
        }
        found[key] = match;
        at = end;
      }
      if (at != tokens.length) mismatch();
    }

    match(clause, pattern);
    LoopRules rules = const {};
    if (loops.isNotEmpty) {
      final body = switch (declaration) {
        MethodDeclaration(:final body) => body,
        FunctionDeclaration(:final functionExpression) =>
          functionExpression.body,
        _ => throw const FormatException(
          'Loop laws require a function or method.',
        ),
      };
      rules = readLoopRules(
        body,
        scanClauses(declaration.root as CompilationUnit),
      );
      final remaining = rules.keys.toSet();
      for (final LoopLaw(:loop, :invariants, :decreases) in loops) {
        if ((loop is! WhileStatement && loop is! ForStatement) ||
            loop.thisOrAncestorOfType<FunctionBody>() != body ||
            invariants.isEmpty ||
            !remaining.remove(loop.offset)) {
          throw const FormatException(
            'Expected an annotated loop in this declaration.',
          );
        }
        final clauses = rules[loop.offset]!;
        if (clauses.length != invariants.length + 1 ||
            clauses.last.kind != 'decreases' ||
            clauses.take(invariants.length).any((c) => c.kind != 'invariant')) {
          throw const FormatException(
            'Expected loop invariants followed by one @decreases.',
          );
        }
        for (final (i, pattern) in [...invariants, decreases].indexed) {
          match(clauses[i], pattern);
        }
      }
      if (remaining.isNotEmpty) {
        throw const FormatException('Unproved loop annotations.');
      }
    }
    if (found.length != parameters.length) {
      throw const FormatException('Unused law parameters.');
    }
    return LawBinding._(declaration, clause.offset, clause.text, found, rules);
  }

  /// Bind a declarative collection goal without inferring it from the body.
  /// Passing this binding to Pur cannot bypass the built-in collection proof.
  static LawBinding collection(AnnotatedNode declaration) {
    final law = headerClauses(declaration)
        .where((c) => c.kind == 'law')
        .singleOrNull;
    if (law == null || _collection(_expression(law.text)) == null) {
      throw const FormatException(
        'Expected one result == collection comprehension.',
      );
    }
    return LawBinding._(declaration, law.offset, law.text, const {});
  }
}

Iterable<Token> _tokens(AstNode node) sync* {
  for (
    var t = node is AnnotatedNode
        ? (node.metadata.firstOrNull?.beginToken ??
              node.firstTokenAfterCommentAndMetadata)
        : node.beginToken;
    ;
    t = t.next!
  ) {
    yield t;
    if (t == node.endToken) return;
  }
}

Expression _expression(String text) {
  final e = parseContractExpression(text);
  if (e == null || _tokens(e).any((t) => t.precedingComments != null)) {
    throw FormatException('Expected one Dart expression, found "$text".');
  }
  return e;
}

Expression? _collection(Expression e) {
  if (e is! BinaryExpression ||
      e.leftOperand is! SimpleIdentifier ||
      (e.leftOperand as SimpleIdentifier).name != 'result' ||
      e.operator.lexeme != '==') {
    return null;
  }
  final rhs = e.rightOperand;
  final elements = switch (rhs) {
    ListLiteral() => rhs.elements,
    SetOrMapLiteral() => rhs.elements,
    _ => null,
  };
  return elements?.singleOrNull is ForElement ? rhs : null;
}

/// Compute the postcondition's recurrence in the original parameter scope.
CollectionEquation collectionGoal(LawBinding binding, FunctionBody body) {
  final expression = _collection(_expression(binding.text));
  if (expression == null) {
    throw const FormatException('Expected a collection law.');
  }
  return translateLaw(expression, body);
}

/// Returns true only for project proofs covering every annotated loop.
bool checkLaw(
  AnnotatedNode node,
  Clause clause,
  String name,
  FunctionBody? body,
  String path,
  String source,
  LawProver? prover,
  LoopRules rules,
) {
  Never fail(String code, String why) =>
      throw Problem(clause.offset, code, '$name: $why');
  try {
    if (headerClauses(node).where((c) => c.kind == 'law').length != 1) {
      fail('invalid_contract', 'Expected one @law per declaration.');
    }
    final expression = _expression(clause.text);
    final literal = _collection(expression);
    if (literal != null) {
      if (body == null) {
        fail('unsupported', 'Collection laws require a function body.');
      }
      final want = translateLaw(literal, body);
      final got = translateCollection(body);
      // The base and one arbitrary step determine the entire finite output.
      // Compare the iteration domain separately, including indexed/entries.
      if (got.source != want.source ||
          got.initial != want.initial ||
          got.key != want.key ||
          got.value != want.value ||
          got.guard != want.guard ||
          got.spread != want.spread) {
        fail(
          'law_unproved',
          'Different collection equations. Expected ${want.source}: ${want.initial}, ${want.next}. '
              'Derived ${got.source}: ${got.initial}, ${got.next}.',
        );
      }
      return false;
    }
    final bound = prover?.call(path, name, source);
    if (bound == null) {
      fail(
        'missing_law_model',
        'Use the project prover for @law ${clause.text}.',
      );
    }
    if (bound.offset != clause.offset ||
        bound.text != clause.text ||
        !bound._matches(node, rules)) {
      fail('law_unproved', 'The model checked a different declaration or law.');
    }
    return bound._loops.isNotEmpty;
  } on UnsupportedTranslation catch (e) {
    fail('unsupported', e.reason);
  } on FormatException catch (e) {
    fail('invalid_contract', e.message);
  }
}
