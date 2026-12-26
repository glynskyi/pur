import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import 'clause.dart';
import 'collections.dart';
import 'decisions.dart';
import 'emissions.dart';
import 'errors.dart';
import 'imports.dart';
import 'invariants/verifier.dart';
import 'laws.dart';
import 'linear.dart';
import 'proof.dart';
import 'report.dart';
import 'sequence.dart';
import 'sort.dart';
import 'transformer.dart';

export 'clause.dart' show declarationScope;

/// Checks Pur directives such as `/// @ensures` without executing [source].
///
/// The analyzer parses source text only. Run `dart analyze` for type checking.
/// Supply [path] and the sources of reachable libraries in [imports], using
/// entry-relative keys or canonical `package:` URIs. Use direct import spellings
/// for model rules. No files are read by this API.
/// Use [modular] to require verified summaries for same-file scalar calls.
/// Imported calls and loop and list state proofs already use this rule.
ContractReport checkContracts(
  String source, {
  String path = 'input.dart',
  Map<String, String> imports = const {},
  bool modular = false,
  LawProver? proveLaw,
}) {
  final input = prepareChecks(source, path, imports, modular, proveLaw);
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
  LawProver? proveLaw,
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
        reply: error.reply,
      ),
    );
  }

  final clauses = scanClauses(parsed.unit);
  final count = clauses.length;
  final contracts = <String>[];
  final sorts = <SortProof>[];
  final loops = <LoopProof>[];
  final lists = <ListStateProof>[];
  final calls = <CallProof>[];
  final sequences = <SequenceProof>[];
  final failures = <FailureProof>[];
  final successes = <SuccessProof>[];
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
        (node, clause, name, body, rules) =>
            checkLaw(node, clause, name, body, path, source, proveLaw, rules),
        report,
        proofs,
        imports,
        sorts,
        loops,
        lists,
        calls,
        sequences,
        failures,
        successes,
        LoopProgram(ProofSources(parsed, path, source, imports), modular),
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
      sequenceProofs: sequences,
      failureProofs: failures,
      successProofs: successes,
    );
  });
}

final class _Checker(
  final Map<int, Clause> pending,
  final List<String> contracts,
  final bool Function(AnnotatedNode, Clause, String, FunctionBody?, LoopRules)
  law,
  final void Function(Problem) report,
  final List<Verification> proofs,
  final Map<String, String> imports,
  final List<SortProof> sorts,
  final List<LoopProof> loops,
  final List<ListStateProof> lists,
  final List<CallProof> calls,
  final List<SequenceProof> sequences,
  final List<FailureProof> failures,
  final List<SuccessProof> successes,
  final LoopProgram program,
) extends RecursiveAstVisitor<void> {
  Iterable<Clause> _rules(AnnotatedNode node, String name) sync* {
    for (final clause in headerClauses(node, pending)) {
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

  bool _law(
    AnnotatedNode node,
    Clause clause,
    String name,
    FunctionBody? body, [
    LoopRules rules = const {},
  ]) {
    try {
      return law(node, clause, name, body, rules);
    } on Problem catch (error) {
      report(error);
      return false;
    }
  }

  void _data(AnnotatedNode node, String name) {
    for (final clause in _rules(node, name)) {
      if (clause.kind == 'law') {
        _law(node, clause, '${declarationScope(node)}$name', null);
      } else {
        report(
          Problem(
            clause.offset,
            'invalid_contract',
            'Only @law is supported here.',
          ),
        );
      }
    }
  }

  @override
  void visitConstructorDeclaration(ConstructorDeclaration node) =>
      _data(node, node.name?.lexeme ?? 'new');

  @override
  void visitFieldDeclaration(FieldDeclaration node) {
    final field = node.fields.variables.singleOrNull;
    if (field != null) _data(node, field.name.lexeme);
  }

  @override
  void visitTopLevelVariableDeclaration(TopLevelVariableDeclaration node) {
    final field = node.variables.variables.singleOrNull;
    if (field != null) _data(node, field.name.lexeme);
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
    var rules = readLoopRules(body, pending);
    final qualified = '${declarationScope(node)}$name';
    void recordLoops() {
      for (final (index, clauses) in rules.values.indexed) {
        for (final clause in clauses) {
          contracts.add(
            '$qualified loop[${index + 1}] @${clause.kind} ${clause.text}'
                .trimRight(),
          );
        }
      }
    }

    final header = <Clause>[];
    for (final clause in _rules(node, name)) {
      if (clause.kind == 'law') {
        if (_law(node, clause, qualified, body, rules)) {
          recordLoops();
          rules = const {};
        }
      } else {
        header.add(clause);
      }
    }
    if (header.isEmpty && rules.isEmpty) return;
    final routine = program.register(
      node,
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
      recordLoops();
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
        case 'success':
          proofs.add((decisions) {
            try {
              successes.add(
                checkSuccess(node, clause, program.sources, decisions),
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
        case 'requires' || 'ensures' || 'unique' || 'increasing':
          values.add(clause);
        case 'sequence' || 'on' || 'awaits':
          try {
            switch (clause.kind) {
              case 'awaits':
                checkAwaits(name, clause, body);
              case 'sequence' when clause.text.startsWith('from '):
                checkBinding(node, clause, program.sources);
              case 'sequence' when clause.text.startsWith('expanded '):
                sequences.add(checkExpanded(node, clause, program.sources));
              case 'sequence':
                Sequence(name, clause).check(body);
              case 'on' when isFailureRule(clause):
                failures.add(checkFailure(node, clause, program.sources));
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
