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

/// Keep every pre/postcondition fixed, including duplicate-sensitive
/// permutation and the frame outside an edited interval.
List<Template> listTemplates() {
  final composed = File('example/checked_calls.dart')
      .readAsStringSync()
      .replaceAll('prioritizeLate(', 'F(')
      .replaceAll('firstLate(', 'G(')
      .replaceAll('promote(', 'H(')
      .replaceAll('promote<T>', 'H<T>');
  final programs = File('example/list_state.dart')
      .readAsStringSync()
      .trim()
      .split('\n\n');
  if (programs.length != 4) {
    throw StateError('Review the list example boundaries.');
  }
  return [
    Template(
      'list partition',
      File('example/partition.dart')
          .readAsStringSync()
          .replaceFirst('int partition(', 'int F('),
      {'left', 'right', 'limit', 'value'},
      stride: 4,
      oracle: 'checkPartition((xs, limit) => F(xs,limit))',
    ),
    Template(
      'calls prioritizeLate',
      composed,
      {'now', 'index', 'i', 'cutoff', 'from'},
      oracle: 'checkLate((xs, now) => F(xs, now))',
      stride: 2,
    ),
    for (final (i, (name, names, stride, oracle)) in [
      (
        'swap',
        {'i', 'j', 'saved'},
        1,
        'checkPair((xs,i,j) => F(xs,i,j),move:false)',
      ),
      (
        'reverse',
        {'lo', 'hi', 'saved'},
        5,
        'checkInPlace((xs) => F(xs),increment:false)',
      ),
      (
        'incrementAll',
        {'i', 'k'},
        2,
        'checkInPlace((xs) => F(xs),increment:true)',
      ),
      ('move', {'from', 'to'}, 1, 'checkPair((xs,i,j) => F(xs,i,j),move:true)'),
    ].indexed)
      Template(
        'list $name',
        programs[i].replaceFirst('void $name', 'void F'),
        names,
        oracle: oracle,
        stride: stride,
      ),
  ];
}
