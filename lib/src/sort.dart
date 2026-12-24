import 'package:analyzer/dart/ast/ast.dart';

import 'clause.dart';
import 'collections.dart' show requireIntegerField;
import 'decisions.dart';
import 'integer.dart';
import 'report.dart';

part 'sort_induction.dart';
part 'sort_loop.dart';
part 'sort_order.dart';
part 'sort_sdk.dart';
part 'sort_selection.dart';

bool _id(Expression? e, String name) => e is SimpleIdentifier && e.name == name;

bool _field(Expression? e, String target, String field) =>
    e is PrefixedIdentifier &&
    e.prefix.name == target &&
    e.identifier.name == field;

Expression _unwrap(Expression e) =>
    e is ParenthesizedExpression ? _unwrap(e.expression) : e;

bool _method(Expression? e, String method) =>
    e is MethodInvocation &&
    !e.isNullAware &&
    !e.isCascaded &&
    e.typeArguments == null &&
    e.methodName.name == method;

VariableDeclaration? _local(Statement s, {bool mutable = false}) {
  if (s is! VariableDeclarationStatement) return null;
  final v = s.variables;
  if (v.isLate || v.isConst || !mutable && !v.isFinal) return null;
  final item = v.variables.singleOrNull;
  return item?.initializer == null ? null : item;
}

String? _listType(TypeAnnotation? type) {
  if (type is NamedType &&
      type.name.lexeme == 'List' &&
      type.question == null &&
      type.importPrefix == null) {
    final t = type.typeArguments?.arguments.singleOrNull;
    if (t is NamedType && t.question == null && t.name.lexeme != 'dynamic') {
      return t.toSource();
    }
  }
  return null;
}

SortProof proveSort(
  AnnotatedNode node,
  String name,
  FormalParameterList? parameters,
  FunctionBody body,
  Clause c,
  Decisions decisions,
  Map<String, String> imports,
) {
  Never invalid() => throw Problem(
    c.offset,
    'invalid_contract',
    '$name: use sorted(items), optionally with a comparator or by: key, stable: true and descending: true.',
  );
  final call = parseContractExpression(c.text);
  if (call is! MethodInvocation ||
      !_method(call, 'sorted') ||
      call.target != null) {
    invalid();
  }
  final args = call.argumentList.arguments;
  if (args.firstOrNull is! SimpleIdentifier) invalid();
  final input = (args.first as SimpleIdentifier).name;
  final options = <String, bool>{};
  String? compare, key, field;
  for (final a in args.skip(1)) {
    if (a is SimpleIdentifier && a == args[1]) {
      compare = a.name;
    } else if (a is NamedArgument) {
      final label = a.name.lexeme;
      final v = a.argumentExpression;
      if (label == 'by' && key == null && field == null) {
        if (v is SimpleIdentifier) {
          key = v.name;
        } else if (v is FunctionExpression &&
            v.typeParameters == null &&
            !v.body.isAsynchronous &&
            v.body is ExpressionFunctionBody) {
          final p = v.parameters?.parameters.singleOrNull;
          final value = (v.body as ExpressionFunctionBody).expression;
          if (p == null ||
              !p.isRequiredPositional ||
              p.name == null ||
              p.name!.lexeme == '_' ||
              p.type != null ||
              p.functionTypedSuffix != null ||
              value is! PrefixedIdentifier ||
              value.prefix.name != p.name!.lexeme) {
            invalid();
          }
          field = value.identifier.name;
        } else {
          invalid();
        }
      } else if ((label == 'stable' || label == 'descending') &&
          v is BooleanLiteral &&
          !options.containsKey(label)) {
        options[label] = v.value;
      } else {
        invalid();
      }
    } else {
      invalid();
    }
  }
  if (compare != null && (key != null || field != null)) invalid();
  final callback = compare ?? key;
  final argsByName = <String, FormalParameter>{};
  for (final p in parameters?.parameters ?? <FormalParameter>[]) {
    final id = p.name?.lexeme;
    if (id == null ||
        id == '_' ||
        argsByName.containsKey(id) ||
        p.functionTypedSuffix != null) {
      invalid();
    }
    argsByName[id] = p;
  }
  final type = _listType(argsByName[input]?.type);
  if (type == null || argsByName.length != (callback == null ? 1 : 2)) {
    invalid();
  }
  if (callback != null) {
    final t = argsByName[callback]?.type;
    final arity = compare == null ? 1 : 2;
    if (!(compare != null && t?.toSource() == 'Comparator<$type>') &&
        !(t is GenericFunctionType &&
            t.question == null &&
            t.returnType?.toSource() == 'int' &&
            t.typeParameters == null &&
            t.parameters.parameters.length == arity &&
            t.parameters.parameters.every(
              (p) =>
                  p.isRequiredPositional &&
                  p.functionTypedSuffix == null &&
                  p.type?.toSource() == type,
            ))) {
      invalid();
    }
  } else if (field != null) {
    requireIntegerField(node, imports, type, field);
  } else if (type != 'int') {
    unsupported(
      c.offset,
      '$name: supply a comparator or an integer key for List<$type>.',
    );
  }
  final returns = switch (node) {
    FunctionDeclaration(:final returnType) ||
    MethodDeclaration(:final returnType) => returnType,
    _ => null,
  };
  final returnsVoid = returns?.toSource() == 'void';
  if (!returnsVoid && _listType(returns) != type ||
      body.isAsynchronous ||
      body.isGenerator) {
    unsupported(
      body.offset,
      '$name: sort in place with void or return a synchronous List<$type>.',
    );
  }
  final spec = _Sort(
    name,
    input,
    compare,
    key,
    field,
    options['stable'] ?? false,
    options['descending'] ?? false,
    returnsVoid,
    type,
    decisions,
  );
  final rule = spec.prove(body);
  return SortProof(
    declaration: name,
    input: input,
    rule: rule,
    inPlace: spec.inPlace,
    stable: spec.stable,
    descending: spec.descending,
  );
}

final class _Sort(
  final String name,
  final String input,
  final String? compare,
  final String? key,
  final String? field,
  final bool stable,
  final bool descending,
  final bool returnsVoid,
  final String itemType,
  final Decisions decisions,
) {
  bool inPlace = false;

  Set<String> get names => {input, ?compare, ?key};

  Never reject(AstNode at, String why) => unsupported(at.offset, '$name: $why');
  Never fail(AstNode at, String code, String why) =>
      throw Problem(at.offset, code, '$name: $why');

  void fresh(AstNode at, String local, Iterable<String> bound) {
    if (local == '_' || names.contains(local) || bound.contains(local)) {
      reject(at, 'Use distinct local names without shadowing.');
    }
  }

  String prove(FunctionBody body) {
    final code = body is BlockFunctionBody
        ? body.block.statements.toList()
        : <Statement>[];
    inPlace = returnsVoid;
    if (returnsVoid && body is ExpressionFunctionBody) {
      return sdk(body.expression, input, indexed: false);
    }
    var list = input;
    Expression? result;
    if (!returnsVoid) {
      result = switch (body) {
        ExpressionFunctionBody(:final expression) => _unwrap(expression),
        _ when code.lastOrNull is ReturnStatement =>
          (code.removeLast() as ReturnStatement).expression,
        _ => null,
      };
      if (result == null) reject(body, 'Return the sorted list.');
      if (code.isEmpty &&
          result is CascadeExpression &&
          result.cascadeSections.length == 1) {
        inPlace = _id(result.target, input);
        if (!inPlace && !copy(result.target)) {
          reject(result, 'Sort the input or a fresh copy.');
        }
        return sdk(
          result.cascadeSections.single,
          input,
          indexed: false,
          cascade: true,
        );
      }
      inPlace = _id(result, input);
    }
    if (!inPlace && result != null) {
      final local = code.isEmpty ? null : _local(code.first, mutable: true);
      if (local == null) reject(body, 'Start with a fresh list copy.');
      list = local.name.lexeme;
      fresh(local, list, const []);
      final initial = local.initializer!;
      code.removeAt(0);
      if (!copy(initial)) {
        if (code case [ExpressionStatement(:final expression)]
            when indexedCopy(initial)) {
          projection(result, list);
          return sdk(expression, list, indexed: true);
        }
        reject(
          initial,
          'Copy $input with toList() or a single spread, or pair every item with its index.',
        );
      }
      if (!_id(result, list)) reject(result, 'Return the sorted copy $list.');
    }
    if (code.firstOrNull case IfStatement shortcut
        when shortcut.elseStatement == null &&
            shortcut.caseClause == null &&
            _shortList(shortcut.expression, list)) {
      final exit = _statements(shortcut.thenStatement).singleOrNull;
      if (exit is! ReturnStatement ||
          !(returnsVoid
              ? exit.expression == null
              : _id(exit.expression, list))) {
        reject(
          shortcut,
          'Return the same list on the empty or singleton path.',
        );
      }
      code.removeAt(0);
    }
    if (code case [ExpressionStatement(:final expression)]) {
      return sdk(expression, list, indexed: false);
    }
    return induction(code, list, body);
  }

  bool _shortList(Expression e, String list) {
    if (_field(e, list, 'isEmpty')) return true;
    if (e is! BinaryExpression || !_field(e.leftOperand, list, 'length')) {
      return false;
    }
    final limit = e.rightOperand;
    return limit is IntegerLiteral &&
        switch (e.operator.lexeme) {
          '<' => limit.value == 2 || limit.value == 1,
          '<=' || '==' => limit.value == 1 || limit.value == 0,
          _ => false,
        };
  }

  bool copy(Expression e) {
    if (e case ListLiteral(
      constKeyword: null,
      elements: [SpreadElement(:final expression, isNullAware: false)],
    )) {
      return _id(expression, input);
    }
    if (e is InstanceCreationExpression &&
        e.constructorName.type.name.lexeme == 'List' &&
        e.constructorName.type.importPrefix == null &&
        (e.constructorName.type.typeArguments == null ||
            _listType(e.constructorName.type) == itemType) &&
        {'of', 'from'}.contains(e.constructorName.name?.name) &&
        e.argumentList.arguments.singleOrNull is SimpleIdentifier) {
      return _id(e.argumentList.arguments.single.argumentExpression, input);
    }
    if (e is MethodInvocation &&
        _id(e.target, 'List') &&
        !names.contains('List') &&
        (_method(e, 'of') || _method(e, 'from')) &&
        e.argumentList.arguments.singleOrNull is SimpleIdentifier) {
      return _id(e.argumentList.arguments.single.argumentExpression, input);
    }
    if (e is MethodInvocation && _id(e.target, input) && _method(e, 'toList')) {
      final args = e.argumentList.arguments;
      final arg = args.singleOrNull;
      return args.isEmpty ||
          arg is NamedArgument &&
              arg.name.lexeme == 'growable' &&
              arg.argumentExpression is BooleanLiteral;
    }
    return false;
  }
}
