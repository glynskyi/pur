import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'clause.dart';
import 'collections.dart';
import 'decisions.dart';
import 'emissions.dart';
import 'errors.dart';
import 'invariants/verifier.dart';
import 'linear.dart';
import 'proof.dart';
import 'report.dart';
import 'sequence.dart';
import 'sort.dart';
import 'transformer.dart';

/// Checks Pur directives such as `/// @ensures` without executing [source].
///
/// The analyzer parses a single file. Run `dart analyze` separately for type
/// checking. [path] is used for diagnostics and need not exist on disk.
/// For collection and mapper rules, [imports] maps direct import URIs to
/// source text. No files are read by this API.
/// Use [modular] to check direct scalar calls using only the verified
/// postconditions. Loop and list state proofs always use this rule.
ContractReport checkContracts(
  String source, {
  String path = 'input.dart',
  Map<String, String> imports = const {},
  bool modular = false,
}) {
  final input = prepareChecks(source, path, imports, modular);
  for (final verify in input.proofs) {
    verify(const BuiltinDecisions());
  }
  return input.finish();
}

typedef Verification = void Function(Decisions);

final class PreparedChecks(
  final List<Verification> proofs,
  final ContractReport Function() finish,
);

PreparedChecks prepareChecks(
  String source,
  String path,
  Map<String, String> imports,
  bool modular,
) {
  final proofs = <Verification>[];
  PreparedChecks empty() => PreparedChecks(proofs, () => ContractReport(0, []));
  if (!contractMarker.hasMatch(source)) return empty();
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
        counterexample: error.counterexample,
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
      final clause = readClause(c);
      if (clause != null) clauses[c.offset] = clause;
    }
    if (token.isEof) break;
  }
  final count = clauses.length;
  final contracts = <String>[];
  final sorts = <SortProof>[];
  final loops = <LoopProof>[];
  final lists = <ListStateProof>[];
  final calls = <CallProof>[];
  if (count == 0) return empty();
  if (parsed.errors.isNotEmpty) {
    for (final error in parsed.errors) {
      report(Problem(error.offset, 'syntax', error.message));
    }
  } else {
    parsed.unit.accept(
      _Checker(
        clauses,
        contracts,
        report,
        proofs,
        imports,
        sorts,
        loops,
        lists,
        calls,
        LoopProgram(imports, parsed.lineInfo, modular),
      ),
    );
    for (final clause in clauses.values) {
      report(
        Problem(
          clause.offset,
          'unattached',
          clause.kind.startsWith('invariant') ||
                  clause.kind.startsWith('decrease')
              ? 'Place // @invariant or // @decreases immediately before a for or while loop.'
              : 'Place a /// directive above a supported declaration.',
        ),
      );
    }
  }
  return PreparedChecks(proofs, () {
    issues.sort(
      (a, b) => a.line == b.line
          ? a.column.compareTo(b.column)
          : a.line.compareTo(b.line),
    );
    return ContractReport(
      count,
      issues,
      contracts: contracts,
      sortProofs: sorts,
      loopProofs: loops,
      listProofs: lists,
      callProofs: calls,
    );
  });
}

String declarationScope(AnnotatedNode node) {
  final owner = node.parent?.parent;
  final name = switch (owner) {
    ClassDeclaration() => owner.namePart.typeName.lexeme,
    EnumDeclaration() => owner.namePart.typeName.lexeme,
    ExtensionDeclaration() =>
      owner.name?.lexeme ??
          'extension on ${owner.onClause?.extendedType.toSource()}',
    MixinDeclaration() => owner.name.lexeme,
    ExtensionTypeDeclaration() => owner.namePart.typeName.lexeme,
    _ => null,
  };
  return name == null ? '' : '$name.';
}

final class _Checker(
  final Map<int, Clause> pending,
  final List<String> contracts,
  final void Function(Problem) report,
  final List<Verification> proofs,
  final Map<String, String> imports,
  final List<SortProof> sorts,
  final List<LoopProof> loops,
  final List<ListStateProof> lists,
  final List<CallProof> calls,
  final LoopProgram program,
) extends RecursiveAstVisitor<void> {
  Iterable<Clause> _rules(AnnotatedNode node, String name) sync* {
    final tokens = node.documentationComment?.tokens ?? <Token>[];
    for (var i = 0; i < tokens.length; i++) {
      final current = pending.remove(tokens[i].offset);
      if (current == null) continue;
      var clause = current;
      if (clause.kind == 'sequence' ||
          (clause.kind == 'ensures' &&
              (clause.text.contains('.where(') ||
                  clause.text.contains('[') ||
                  clause.text.contains('forall(') ||
                  clause.text.endsWith('&&')))) {
        while (i + 1 < tokens.length) {
          final next = tokens[i + 1].lexeme;
          if (!next.startsWith('///')) break;
          final line = next.substring(3).trim();
          // A call or spread list can be wrapped at a delimiter. A
          // complete step only continues at the next arrow.
          if (line.isEmpty ||
              line.startsWith('@') ||
              (!(clause.kind == 'sequence' && line.startsWith('->')) &&
                  !clause.text.endsWith('&&') &&
                  !clause.text.endsWith('=>') &&
                  !clause.text.endsWith('(') &&
                  !clause.text.endsWith('[') &&
                  !clause.text.endsWith(','))) {
            break;
          }
          clause = Clause(clause.offset, clause.kind, '${clause.text} $line');
          i++;
        }
      }
      contracts.add(
        '${declarationScope(node)}$name @${clause.kind} ${clause.text}'
            .trimRight(),
      );
      yield clause;
    }
  }

  @override
  void visitClassDeclaration(ClassDeclaration node) {
    for (final clause in _rules(node, node.namePart.typeName.lexeme)) {
      try {
        switch (clause.kind) {
          case 'transformer':
            checkTransformer(node, clause);
          case 'ensures' when clause.text.startsWith('sameKey'):
            checkStorageKey(node, clause);
          case 'ensures':
            checkLatest(node, clause, report);
          default:
            throw Problem(
              clause.offset,
              'invalid_contract',
              'Use @transformer, @ensures latest(Event) or @ensures sameKey(read, write) on a class.',
            );
        }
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
    final rules = readLoopRules(body, pending);
    final header = _rules(node, name).toList();
    if (header.isEmpty && rules.isEmpty) return;
    final qualified = '${declarationScope(node)}$name';
    final routine = program.register(
      node,
      name,
      qualified,
      parameters,
      body,
      header,
      rules,
    );
    void checkState(Decisions decisions) {
      try {
        final evidence = program.verify(routine, decisions);
        loops.addAll(evidence.loops);
        if (evidence.list case final proof?) lists.add(proof);
        calls.addAll(evidence.calls);
      } on Problem catch (error) {
        report(error);
      } on Inconclusive catch (error) {
        report(Problem(body.offset, 'inconclusive', '$name: ${error.reason}'));
      }
    }

    if (routine.stateProof) {
      for (final (index, clauses) in rules.values.indexed) {
        for (final clause in clauses) {
          contracts.add(
            '$qualified loop[${index + 1}] @${clause.kind} ${clause.text}'
                .trimRight(),
          );
        }
      }
      proofs.add(checkState);
      return;
    }
    final values = <Clause>[];
    final counts = <Clause>[];
    late final transfer = ListTransfer(node, name, parameters, body, imports);
    final emissions = <Clause>[];
    for (final clause in header) {
      switch (clause.kind) {
        case 'ensures' when RegExp(r'^sorted\s*\(').hasMatch(clause.text):
          proofs.add((decisions) {
            try {
              sorts.add(
                proveSort(
                  node,
                  '${declarationScope(node)}$name',
                  parameters,
                  body,
                  clause,
                  decisions,
                  imports,
                ),
              );
            } on Problem catch (error) {
              report(error);
            } on Inconclusive catch (error) {
              report(
                Problem(
                  clause.offset,
                  'inconclusive',
                  '$name: ${error.reason}',
                ),
              );
            }
          });
        case 'ensures' when RegExp(r'^calls\s*\(').hasMatch(clause.text):
          counts.add(clause);
        case 'ensures' when clause.text.startsWith('case '):
          try {
            if (returnsList(node) && !returnsSwitch(body)) {
              if (isEnumMap(body)) {
                values.add(clause);
              } else {
                transfer.check(clause);
              }
            } else {
              checkMapping(node, name, clause, parameters, body);
            }
          } on Problem catch (error) {
            report(error);
          }
        case 'emits':
          emissions.add(clause);
        case 'requires' || 'ensures' || 'unique' || 'increasing':
          values.add(clause);
        case 'sequence' || 'on' || 'awaits':
          try {
            switch (clause.kind) {
              case 'awaits':
                checkAwaits(name, clause, body);
              case 'sequence':
                Sequence(name, clause).check(body);
              case 'on':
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
              'Unknown contract directive "@${clause.kind}".',
            ),
          );
      }
    }
    if (emissions.isNotEmpty) {
      try {
        Emissions(name).check(body, emissions);
      } on Problem catch (error) {
        report(error);
      }
    }
    final conditions = values.where((c) => c.kind == 'requires').toList();
    for (final count in counts) {
      proofs.add((decisions) {
        try {
          Proof(node, name, decisions).checkCalls(
            parameters,
            body,
            conditions,
            count,
            imports,
            declarationScope(node),
          );
        } on Problem catch (error) {
          report(error);
        } on Inconclusive catch (error) {
          report(
            Problem(count.offset, 'inconclusive', '$name: ${error.reason}'),
          );
        }
      });
    }
    if (values.isEmpty ||
        counts.isNotEmpty && conditions.length == values.length) {
      return;
    }
    proofs.add((decisions) {
      try {
        if (program.usesSummaries(routine)) {
          checkState(decisions);
        } else if (returnsList(node)) {
          ListProof(
            node,
            name,
            parameters,
            body,
            imports,
            decisions,
          ).check(values);
        } else {
          final proof = Proof(node, name, decisions);
          if (!proof.checkReduction(
            parameters,
            body,
            values,
            declarationScope(node),
          )) {
            proof.check(parameters, body, values);
          }
        }
      } on Problem catch (error) {
        report(error);
      } on Inconclusive catch (error) {
        report(
          Problem(
            values.first.offset,
            'inconclusive',
            '$name: ${error.reason}',
          ),
        );
      }
    });
  }
}
