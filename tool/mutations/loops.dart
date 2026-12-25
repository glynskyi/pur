import 'dart:io';

import 'run.dart';

// Keep the public examples and their postconditions fixed. Generate edits to
// guards, updates, invariants and return statements, including pairs of edits.
List<Template> loopTemplates() {
  final examples = File('example/invariants.dart').readAsStringSync();
  final start = examples.indexOf('/// @ensures result == -1');
  final end = examples.indexOf('class const Stop');
  return [
    Template(
      'loop transfer',
      examples.substring(0, start).replaceFirst('transfer(', 'F('),
      {'units', 'moved', 'remaining'},
      oracle: 'checkTransfer((n) => F(n))',
    ),
    Template(
      'loop firstAbove',
      examples.substring(start, end).replaceFirst('firstAbove(', 'F('),
      {'limit', 'i', 'k'},
      oracle: 'checkFirst((xs, limit) => F(xs, limit))',
    ),
    const Template(
      'loop same',
      """
/// @ensures result == (a.length == b.length && forall(0, a.length, (j) => a[j] == b[j]))
bool F(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  // @invariant 0 <= i && i <= a.length
  // @invariant forall(0, i, (k) => a[k] == b[k])
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
""",
      {'a', 'b', 'i', 'k'},
      oracle: 'checkSame((a, b) => F(a, b))',
    ),
  ];
}
