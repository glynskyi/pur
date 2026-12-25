import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/token.dart';
import 'package:analyzer/dart/ast/visitor.dart';

import '../clause.dart';
import '../collections.dart' show loopElementType, loopFields;
import '../decisions.dart';
import '../linear.dart';
import '../report.dart';
import 'logic.dart';

part 'expressions.dart';
part 'loops.dart';
part 'lists.dart';

typedef LoopRules = Map<int, List<Clause>>;

/// Only a scanner comment on the loop token binds a rule. Leave misplaced
/// markers in pending so the standard orphan check still diagnoses them.
LoopRules readLoopRules(FunctionBody body, Map<int, Clause> pending) {
  if (!pending.values.any(
    (c) =>
        (c.kind == 'invariant' || c.kind == 'decreases') &&
        body.offset < c.offset &&
        c.offset < body.end,
  )) {
    return const {};
  }
  final collector = _Collector(pending);
  body.accept(collector);
  return collector.rules;
}

final class _Collector(final Map<int, Clause> pending)
    extends RecursiveAstVisitor<void> {
  final rules = <int, List<Clause>>{};
  void read(Statement s) {
    for (Token? c = s.beginToken.precedingComments; c != null; c = c.next) {
      final clause = pending[c.offset];
      if (clause != null &&
          (clause.kind == 'invariant' || clause.kind == 'decreases')) {
        (rules[s.offset] ??= []).add(pending.remove(c.offset)!);
      }
    }
  }

  @override
  void visitForStatement(ForStatement node) {
    read(node);
    super.visitForStatement(node);
  }

  @override
  void visitWhileStatement(WhileStatement node) {
    read(node);
    super.visitWhileStatement(node);
  }

  @override
  void visitFunctionExpression(FunctionExpression node) {}
}

enum _Jump { normal, next, stop }

final class _State(
  final Map<String, Object> env,
  final List<Fact> facts, [
  final _Jump jump = _Jump.normal,
]) {
  _State assume(Fact f) => f == yes ? this : _State(env, [...facts, f], jump);
  _State bind(String id, Object value) =>
      _State({...env, id: value}, facts, jump);
  _State leave(_State outer) =>
      _State({for (final id in outer.env.keys) id: env[id]!}, facts, jump);
  _State go(_Jump kind) => _State(env, facts, kind);
}

List<LoopProof> verifyLoops(
  AnnotatedNode node,
  String name,
  FormalParameterList? signature,
  FunctionBody body,
  List<Clause> header,
  LoopRules rules,
  Map<String, String> imports,
  Decisions backend,
) {
  final result = switch (node) {
    MethodDeclaration(:final returnType) ||
    FunctionDeclaration(:final returnType) => returnType?.toSource(),
    _ => null,
  };
  if (signature == null ||
      body is! BlockFunctionBody ||
      body.isAsynchronous ||
      body.isGenerator ||
      !const {'int', 'bool', 'void'}.contains(result)) {
    unsupported(
      body.offset,
      '$name: put loop rules in a synchronous int, bool or void function.',
    );
  }
  final proof = _Verifier(node, name, result!, rules, imports, backend);
  return proof.verify(signature, body.block, header);
}

final class _Verifier(
  final AnnotatedNode node,
  final String name,
  final String result,
  final LoopRules rules,
  final Map<String, String> imports,
  final Decisions backend,
) {
  late final memory = _Memory(fresh);
  late final fieldType = loopFields(node, imports);
  bool quantifying = false;
  final posts = <Clause>[];
  final parsed = <Clause, Expression>{};
  final reports = <int, LoopProof>{};
  late final Map<String, Object> inputs;
  var symbols = 0, budget = 15000;
  Linear fresh() => Linear.variable('#${symbols++}');

  Never fail(int at, String code, String message) =>
      throw Problem(at, code, '$name: $message');
  Never reject(AstNode at, String message) =>
      unsupported(at.offset, '$name: $message');
  void tick() {
    if (--budget < 0) {
      throw const Inconclusive(
        'Too many paths or terms. Split the loop proof.',
      );
    }
  }

  Expression parse(Clause c) => parsed.putIfAbsent(
    c,
    () =>
        parseContractExpression(c.text) ??
        fail(
          c.offset,
          'invalid_contract',
          'Expected an expression after @${c.kind}.',
        ),
  );

  void freshName(String id, int at, _State s) {
    if (s.env.containsKey(id) || id == '_' || id == 'result') {
      fail(
        at,
        'unsupported',
        'Use distinct local names. result is reserved for the return value.',
      );
    }
  }

  _State symbolic(_State s, String id, bool boolean) {
    final x = fresh();
    return boolean
        ? s.bind(id, le(one, x))
        : s.bind(id, x).assume(nativeRange(x));
  }

  List<LoopProof> verify(
    FormalParameterList signature,
    Block block,
    List<Clause> header,
  ) {
    var s = _State({}, []);
    for (final p in signature.parameters) {
      final id = p.name?.lexeme;
      if (id == null || p.functionTypedSuffix != null) {
        reject(p, 'Declare each loop input explicitly.');
      }
      freshName(id, p.offset, s);
      final type = p.type?.toSource();
      if (type == 'int' || type == 'bool') {
        s = symbolic(s, id, type == 'bool');
      } else {
        final element = loopElementType(p.type);
        if (element == null) {
          reject(p, 'Use int, bool or List<T> with non-nullable elements.');
        }
        final length = fresh();
        s = s
            .bind(id, _ListInput(id, element, length))
            .assume(le(zero, length).and(le(length, highest)));
      }
    }
    inputs = s.env;
    for (final c in header) {
      switch (c.kind) {
        case 'requires':
          s = s.assume(condition(c, s));
          if (decide(s.facts) == null) {
            fail(
              c.offset,
              'impossible_requires',
              'No input satisfies the preconditions.',
            );
          }
        case 'ensures':
          parse(c);
          posts.add(c);
        default:
          fail(
            c.offset,
            'invalid_contract',
            'Use @requires and @ensures above a function with loop rules.',
          );
      }
    }
    final exits = exec(block, s);
    for (final exit in exits) {
      if (exit.jump != _Jump.normal) {
        reject(block, 'Unexpected control transfer.');
      }
      if (result == 'void') {
        finish(exit, null, block.rightBracket.offset);
      } else {
        prove(
          exit,
          no,
          block.rightBracket.offset,
          'missing_return',
          'A path may reach the end without returning.',
        );
      }
    }
    for (final offset in rules.keys) {
      if (!reports.containsKey(offset)) {
        fail(offset, 'unattached', 'This loop has no checked entry.');
      }
    }
    return [for (final offset in rules.keys) reports[offset]!];
  }

  Model? decide(List<Fact> facts) => solveFacts(backend, memory.expand(facts));

  void prove(_State s, Fact claim, int at, String code, String reason) {
    tick();
    if (claim == yes) return;
    final model = decide([...s.facts, claim.not]);
    if (model == null) return;
    final values = <String>[];
    for (final MapEntry(:key, :value) in s.env.entries) {
      if (value is Linear && value.terms.keys.every(model.containsKey)) {
        values.add('$key=${value.evaluate(model)}');
      } else if (value is _ListInput &&
          value.length.terms.keys.every(model.containsKey)) {
        values.add('$key.length=${value.length.evaluate(model)}');
      }
    }
    final state = values.isEmpty
        ? ''
        : ' Abstract state: ${values.join(', ')}.';
    fail(at, code, '$reason$state');
  }

  void finish(_State s, Object? value, int offset) {
    if (!(result == 'int' && value is Linear ||
        result == 'bool' && value is Fact ||
        result == 'void' && value == null)) {
      fail(offset, 'unsupported', 'Expected a $result return.');
    }
    final visible = _State({...inputs, 'result': ?value}, s.facts);
    for (final c in posts) {
      prove(
        s,
        condition(c, visible),
        c.offset,
        'unproved_exit',
        'Cannot establish ${c.text} on an exit. Check the return value and loop invariants.',
      );
    }
  }

  Fact condition(Clause c, _State s) => boolean(eval(parse(c), s, c), c.offset);
  Fact boolean(Object value, int at) => value is Fact
      ? value
      : fail(at, 'unsupported', 'Expected a Boolean condition.');
  Linear integer(Object value, int at) => value is Linear
      ? value
      : fail(at, 'unsupported', 'Expected an integer expression.');
}
