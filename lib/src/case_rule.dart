import 'package:analyzer/dart/ast/ast.dart';

import 'clause.dart';
import 'invocations.dart';

final _caseRule = RegExp('^case ($callPath)\\(\\)\\s*=>\\s*(.+)\$');

({String type, String output}) readCase(Clause clause) {
  final rule = _caseRule.firstMatch(clause.text);
  if (rule == null) {
    throw Problem(
      clause.offset,
      'invalid_contract',
      'Use @ensures case Input() => Output(field).',
    );
  }
  return (type: rule[1]!, output: rule[2]!);
}

/// Only equate shorthand and qualified members when the expected owner is
/// known. A bare identifier could be a local binding.
String? memberOf(Expression? value, String owner) => switch (value) {
  DotShorthandPropertyAccess(:final propertyName) => propertyName.name,
  PrefixedIdentifier(:final prefix, :final identifier)
      when prefix.name == owner =>
    identifier.name,
  _ => null,
};
