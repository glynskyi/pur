import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';

import 'clause.dart';
import 'decisions.dart';
import 'imports.dart';
import 'integer.dart';
import 'linear.dart';
import 'replay_types.dart';
import 'report.dart';
import 'translation.dart';

part 'expressions.dart';
part 'instants.dart';
part 'enums.dart';
part 'calls.dart';
part 'list_step.dart';
part 'induction.dart';
part 'call_count.dart';

final _min = Integer.number(-(BigInt.one << 63));
final _max = Integer.number((BigInt.one << 63) - BigInt.one);

typedef _Value = (_Path, Object);
typedef _EnumValue = ({String type, String name});

// A path contains symbolic int values and concrete bool/enum values.
// A split only keeps paths with a witness. Losing precision fails the check.
final class _Path(
  final Map<String, Object> env,
  final List<Integer> facts,
  final Decisions decisions,
) {
  _Path bind(String name, Object value) =>
      _Path({...env, name: value}, facts, decisions);

  _Path? assuming(Integer constraint) {
    // Every existing path is satisfiable. Constant guards need no new query.
    if (constraint.isConstant) {
      return constraint.constant <= BigInt.zero ? this : null;
    }
    final next = [...facts, constraint];
    return decisions.decide(next) == null ? null : _Path(env, next, decisions);
  }

  String describe(Iterable<String> inputs, [Object? result]) {
    final model = decisions.decide(facts)!;
    String display(Object value) => switch (value) {
      Integer() => value.evaluate(model).toString(),
      _Instant() => value.describe(model),
      _EnumValue(:final type, :final name) => '$type.$name',
      _ => value.toString(),
    };
    return [
      for (final name in inputs) '$name=${display(env[name]!)}',
      if (result != null) 'result=${display(result)}',
    ].join(', ');
  }
}

final class _Context(final Decisions decisions) {
  final stack = <AnnotatedNode>{};
  var budget = 30000;
}

final class Proof {
  Proof(this.node, this.name, Decisions decisions)
    : _context = _Context(decisions);
  Proof._child(this.node, this.name, this._context);
  final AnnotatedNode node;
  final String name;
  final _Context _context;
  final _inputs = <String>[];
  final _fields = <String>{};
  final _ensures = <Clause, Expression>{};
  late final _enums = _EnumDomain(node);
  final _relations = <_Relation>[];
  late final String _resultType;

  void check(
    FormalParameterList? parameters,
    FunctionBody body,
    List<Clause> clauses,
  ) {
    final outputType = switch (node) {
      MethodDeclaration(:final returnType) ||
      FunctionDeclaration(:final returnType) => returnType?.toSource(),
      _ => null,
    };
    if (outputType != 'int' &&
        outputType != 'bool' &&
        !_enums.values.containsKey(outputType)) {
      unsupported(
        clauses.first.offset,
        '$name: declare an int, bool or same-file enum return type.',
      );
    }
    _resultType = outputType!;
    if (body.isAsynchronous || body.isGenerator) {
      unsupported(
        body.offset,
        '$name: value contracts require a synchronous function.',
      );
    }
    final paths = _inputsFor(parameters);
    var active = paths;
    for (final clause in clauses) {
      if (clause.kind == 'unique' || clause.kind == 'increasing') {
        if (clause.text.isNotEmpty ||
            _resultType != 'int' ||
            _enums.receiver == null ||
            node is! MethodDeclaration ||
            !(node as MethodDeclaration).isGetter ||
            clauses.any((c) => c.kind == 'requires')) {
          throw Problem(
            clause.offset,
            'invalid_contract',
            'Use @${clause.kind} alone on a same-file int enum getter without requires.',
          );
        }
        _relations.add(_Relation(clause));
        continue;
      }
      final expression = _parse(clause);
      if (clause.kind == 'ensures') {
        _ensures[clause] = expression;
      } else {
        active = [
          for (final path in active)
            for (final (next, value) in _eval(expression, path, clause))
              if (_bool(value, clause.offset)) next,
        ];
        if (active.isEmpty) {
          throw Problem(
            clause.offset,
            'impossible_requires',
            '$name: no input satisfies all preconditions.',
          );
        }
      }
    }
    if (_ensures.isEmpty && _relations.isEmpty) {
      throw Problem(
        clauses.first.offset,
        'invalid_contract',
        '$name: pair requires with at least one ensures clause.',
      );
    }
    for (final path in active) {
      _checkResults(_execute(body, path));
    }
  }

  // Body interpretation is shared by root proofs and calls. The caller
  // receives actual return expressions, never an assumed postcondition.
  List<_Value> _execute(FunctionBody body, _Path path) {
    if (_context.stack.length >= 32 || !_context.stack.add(node)) {
      unsupported(
        body.offset,
        '$name: recursive or deeply nested calls are unsupported.',
      );
    }
    try {
      if (body.isAsynchronous || body.isGenerator) {
        unsupported(body.offset, 'Expected a synchronous function.');
      }
      switch (body) {
        case ExpressionFunctionBody(:final expression):
          return _eval(expression, path, null).toList();
        case BlockFunctionBody(:final block):
          final results = <_Value>[];
          if (_run(block, path, results).isNotEmpty) {
            throw Problem(
              block.rightBracket.offset,
              'missing_return',
              '$name: a reachable path has no return value.',
            );
          }
          return results;
        default:
          unsupported(body.offset, '$name: provide a function body.');
      }
    } finally {
      _context.stack.remove(node);
    }
  }

  List<_Path> _inputsFor(FormalParameterList? parameters) {
    final base = <String, Object>{};
    final facts = <Integer>[];
    final choices = <String, List<Object>>{};
    if (_enums.receiver case final type?) {
      choices['this'] = _enums.values[type]!;
      _inputs.add('this');
    }
    final inputs = <FormalParameter>[...?parameters?.parameters];
    // Model immutable primary-constructor fields as entry values. Callers
    // and object construction remain outside a getter's local proof.
    final owner = node.parent?.parent;
    if ((node, owner) case (
      MethodDeclaration(isGetter: true, isStatic: false),
      ClassDeclaration(
        namePart: PrimaryConstructorDeclaration(:final formalParameters),
      ),
    )) {
      for (final field in formalParameters.parameters) {
        if (field.isFinal &&
            field.functionTypedSuffix == null &&
            const {
              'int',
              'bool',
              'DateTime',
              'Jiffy',
            }.contains(field.type?.toSource()) &&
            field.name != null) {
          inputs.add(field);
          _fields.add(field.name!.lexeme);
        }
      }
    }
    for (final param in inputs) {
      final key = param.name?.lexeme;
      if (key == null ||
          key == 'result' ||
          (key == 'index' && _enums.receiver != null) ||
          key == '_' ||
          param.functionTypedSuffix != null) {
        unsupported(
          param.offset,
          '$name: use named inputs. "result" is reserved.',
        );
      }
      _inputs.add(key);
      switch (param.type?.toSource()) {
        case 'int':
          final x = Integer.variable(key);
          base[key] = x;
          facts.addAll([_min - x, x - _max]);
        case 'bool':
          choices[key] = [false, true];
        case 'DateTime' || 'Jiffy':
          final type = param.type!.toSource();
          if (type == 'Jiffy' && !importsJiffy(node)) {
            unsupported(param.offset, 'Use a direct unprefixed Jiffy import.');
          }
          base[key] = _Instant.input(key, facts, type: type);
        default:
          final values = _enums.values[param.type?.toSource()];
          if (values == null) {
            unsupported(
              param.offset,
              '$name: give $key an explicit int, bool, DateTime, Jiffy or same-file enum type.',
            );
          }
          choices[key] = values;
      }
    }
    if (_inputs.length > 32) throw const Inconclusive('Too many inputs.');
    var paths = [_Path(base, facts, _context.decisions)];
    for (final entry in choices.entries) {
      if (entry.value.isEmpty || paths.length * entry.value.length > 1024) {
        throw const Inconclusive(
          'Split the finite input domain into smaller contracts.',
        );
      }
      paths = [
        for (final path in paths)
          for (final value in entry.value) path.bind(entry.key, value),
      ];
    }
    if (_enums.receiver != null) {
      paths = [
        for (final p in paths)
          p.bind('index', _enums.index(p.env['this'] as _EnumValue)),
      ];
    }
    return paths;
  }

  Expression _parse(Clause clause) {
    final expression = parseContractExpression(clause.text);
    if (expression != null) return expression;
    throw Problem(
      clause.offset,
      'invalid_contract',
      '$name: expected one Dart expression after ${clause.kind}.',
    );
  }

  // Return only paths that can reach the next statement.
  List<_Path> _run(Statement statement, _Path path, List<_Value> results) {
    switch (statement) {
      case Block(:final statements):
        var paths = [path];
        for (final child in statements) {
          paths = [
            for (final current in paths) ..._run(child, current, results),
          ];
        }
        return [
          for (final p in paths) _Path(path.env, p.facts, _context.decisions),
        ];
      case IfStatement(caseClause: null):
        final paths = <_Path>[];
        for (final (next, value) in _eval(statement.expression, path, null)) {
          final branch = _bool(value, statement.offset)
              ? statement.thenStatement
              : statement.elseStatement;
          paths.addAll(branch == null ? [next] : _run(branch, next, results));
        }
        return paths;
      case VariableDeclarationStatement(:final variables)
          when (variables.isFinal || variables.isConst) &&
              !variables.isLate &&
              [
                null,
                'int',
                'bool',
                'DateTime',
                'Jiffy',
              ].contains(variables.type?.toSource()):
        var paths = [path];
        for (final variable in variables.variables) {
          final key = variable.name.lexeme;
          final initializer = variable.initializer;
          if (initializer == null ||
              paths.any((p) => p.env.containsKey(key)) ||
              key == '_' ||
              key == 'result') {
            unsupported(
              variable.offset,
              'Use a fresh, initialized local name.',
            );
          }
          paths = [
            for (final p in paths)
              for (final (next, value) in _eval(initializer, p, null))
                next.bind(key, value),
          ];
        }
        return paths;
      case ReturnStatement(expression: final expression?):
        results.addAll(_eval(expression, path, null));
        return [];
      default:
        unsupported(
          statement.offset,
          '$name: use final locals, if/else and return.',
        );
    }
  }

  void _checkResults(List<_Value> results) {
    for (final (next, result) in results) {
      if (!_hasType(result, _resultType)) {
        unsupported(node.offset, '$name: expected a $_resultType result.');
      }
      for (final relation in _relations) {
        relation.record(
          next.env['this'] as _EnumValue,
          (result as Integer).constant,
        );
      }
      final visible = _Path(
        {
          for (final key in {..._inputs, if (_enums.receiver != null) 'index'})
            if (next.env.containsKey(key)) key: next.env[key]!,
          'result': result,
        },
        next.facts,
        _context.decisions,
      );
      for (final entry in _ensures.entries) {
        for (final (witness, value) in _eval(entry.value, visible, entry.key)) {
          if (!_bool(value, entry.key.offset)) {
            throw Problem(
              entry.key.offset,
              'ensures_failed',
              '$name: ${entry.key.text} fails for ${witness.describe(_inputs, result)}.',
              _scalarExample(witness, result, entry.key, entry.value),
            );
          }
        }
      }
    }
  }

  // Re-evaluate the independent bound on the same concrete inputs. A bound
  // depending on the buggy result would produce a misleading regression.
  Counterexample? _scalarExample(
    _Path path,
    Object result,
    Clause clause,
    Expression rule,
  ) {
    if (node is! FunctionDeclaration ||
        result is! Integer ||
        rule is! BinaryExpression ||
        !_id(rule.leftOperand, 'result') ||
        RegExp(r'\bresult\b').hasMatch(rule.rightOperand.toSource())) {
      return null;
    }
    final model = path.decisions.decide(path.facts)!;
    final args = <String, Object>{};
    final concrete = <String, Object>{};
    for (final key in _inputs) {
      final v = path.env[key];
      if (v is Integer) {
        final n = v.evaluate(model);
        args[key] = n.toInt();
        concrete[key] = Integer.number(n);
      } else if (v is bool) {
        args[key] = v;
        concrete[key] = v;
      } else {
        return null;
      }
    }
    final rhs = _eval(
      rule.rightOperand,
      _Path(concrete, const [], path.decisions),
      clause,
    ).singleOrNull?.$2;
    if (rhs is! Integer || !rhs.isConstant || !rhs.constant.isValidInt) {
      return null;
    }
    return Counterexample(
      declaration: name,
      inputs: args,
      actual: result.evaluate(model).toInt(),
      expected: rhs.constant.toInt(),
      relation: rule.operator.lexeme,
    );
  }

  bool _bool(Object value, int offset) {
    if (value is bool) return value;
    unsupported(offset, '$name: expected a boolean condition.');
  }
}
