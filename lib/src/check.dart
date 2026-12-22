import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'clause.dart';
import 'errors.dart';
import 'linear.dart';
import 'proof.dart';
import 'report.dart';
import 'sequence.dart';
import 'transformer.dart';

/// Checks the `/// @contract` directives in [source] without executing it.
///
/// The analyzer parses a single file. Run `dart analyze` separately for type
/// checking. [path] is used for diagnostics and need not exist on disk.
ContractReport checkContracts(String source, {String path = 'input.dart'}) {
  if (!source.contains('@contract')) return ContractReport(0, []);
  final parsed = parseString(
    content: source,
    path: path,
    throwIfDiagnostics: false,
  );
  final issues = <ContractIssue>[];
  void report(Problem error) {
    final location = parsed.lineInfo.getLocation(error.offset);
    issues.add(
      ContractIssue(
        path: path,
        line: location.lineNumber,
        column: location.columnNumber,
        code: error.code,
        message: error.message,
      ),
    );
  }

  final clauses = <int, Clause>{};
  // Use scanner tokens, never a source regex. Strings that quote a contract
  // (including test fixtures) are not contracts. Also find orphan comments.
  for (
    Token? token = parsed.unit.beginToken;
    token != null;
    token = token.next
  ) {
    for (Token? c = token.precedingComments; c != null; c = c.next) {
      final match = _directive.firstMatch(c.lexeme);
      if (match != null) {
        clauses[c.offset] = Clause(
          c.offset,
          match[1] ?? '',
          (match[2] ?? '').trim(),
        );
      }
    }
    if (token.isEof) break;
  }
  final count = clauses.length;
  if (count == 0) return ContractReport(0, []);
  if (parsed.errors.isNotEmpty) {
    for (final error in parsed.errors) {
      report(Problem(error.offset, 'syntax', error.message));
    }
  } else {
    parsed.unit.accept(_Checker(clauses, report));
    for (final clause in clauses.values) {
      report(
        Problem(
          clause.offset,
          'unattached',
          'Use /// @contract on a supported declaration.',
        ),
      );
    }
  }
  issues.sort(
    (a, b) => a.line == b.line
        ? a.column.compareTo(b.column)
        : a.line.compareTo(b.line),
  );
  return ContractReport(count, issues);
}

final _directive = RegExp(r'^//[/]?\s*@contract\b(?:\s+(\S+))?(.*)$');

final class _Checker(
  final Map<int, Clause> pending,
  final void Function(Problem) report,
) extends RecursiveAstVisitor<void> {
  @override
  void visitClassDeclaration(ClassDeclaration node) {
    for (final token in node.documentationComment?.tokens ?? <Token>[]) {
      final clause = pending.remove(token.offset);
      if (clause == null) continue;
      if (clause.kind != 'transformer') {
        report(
          Problem(
            clause.offset,
            'invalid_contract',
            'Only transformer clauses belong on classes.',
          ),
        );
        continue;
      }
      try {
        checkTransformer(node, clause);
      } on Problem catch (error) {
        report(error);
      }
    }
    super.visitClassDeclaration(node);
  }

  @override
  void visitFunctionDeclaration(FunctionDeclaration node) {
    if (node.parent is CompilationUnit) {
      _check(
        node,
        node.name.lexeme,
        node.functionExpression.parameters,
        node.functionExpression.body,
      );
    }
  }

  @override
  void visitMethodDeclaration(MethodDeclaration node) {
    _check(node, node.name.lexeme, node.parameters, node.body);
  }

  void _check(
    AnnotatedNode node,
    String name,
    FormalParameterList? parameters,
    FunctionBody body,
  ) {
    final values = <Clause>[];
    for (final token in node.documentationComment?.tokens ?? <Token>[]) {
      final clause = pending.remove(token.offset);
      if (clause == null) continue;
      switch (clause.kind) {
        case 'requires' || 'ensures':
          values.add(clause);
        case 'sequence' || 'on':
          try {
            if (clause.kind == 'sequence') {
              Sequence(name, clause).check(body);
            } else {
              ErrorPolicy(name, clause).check(body);
            }
          } on Problem catch (error) {
            report(error);
          }
        default:
          report(
            Problem(
              clause.offset,
              'invalid_contract',
              'Unknown @contract directive "${clause.kind}".',
            ),
          );
      }
    }
    if (values.isEmpty) return;
    try {
      Proof(node, name).check(parameters, body, values);
    } on Problem catch (error) {
      report(error);
    } on Inconclusive catch (error) {
      report(
        Problem(values.first.offset, 'inconclusive', '$name: ${error.reason}'),
      );
    }
  }
}
