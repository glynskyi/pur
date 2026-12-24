import 'dart:io';

import 'package:path/path.dart' as path;

import 'source.dart';

/// One local change per member. The parser must still succeed, then both
/// solvers must find SAT for the specified negated conclusion. Changes to
/// unsupported statements and signatures are tested separately.
const challenges = [
  (
    'KtxScope.takeUnless',
    '? null : this',
    '? null : null',
    'nullable selection',
  ),
  ('KtxPairToList.toList', r'$1', r'$2', 'index 0'),
  ('KtxComparator.reversed', 'this(b, a)', 'this(a, a)', 'order'),
  ('naturalOrder', 'a.compareTo(b)', 'b.compareTo(b)', 'order'),
  (
    'compareBy',
    'second, third, fourth, fifth);',
    'third, second, fourth, fifth);',
    'compareValuesBy argument 3',
  ),
  (
    'KtxIterableTransform.windowed',
    'step: step',
    'step: size',
    'windowsOf argument 1',
  ),
  (
    'KtxIterableTransform.chunked',
    'step: size',
    'step: 1',
    'touching boundaries',
  ),
  (
    'KtxList.sortWith',
    'stableSort(this,',
    'stableSort(toList(),',
    'mutated target',
  ),
  (
    'KtxIterableSort.sortedByDescending',
    'descending: true',
    'descending: false',
    'key orientation',
  ),
  ('KtxString.windowed', 'size: size', 'size: step', 'windowsOf argument 0'),
  ('buildList', 'List.unmodifiable(list)', 'list', 'read-only'),
  ('KtxString.ifEmpty', 'isEmpty ?', '!isEmpty ?', 'value'),
  ('KtxScope.takeIf', '? this :', '? null :', 'nullable selection'),
  ('KtxTripleToList.toList', r'$2', r'$3', 'index 1'),
  (
    'repeat',
    'index < times',
    'index <= times',
    'one callback then strict progress',
  ),
  ('compareValues', '? 0 : -1', '? 0 : 1', 'extended order'),
  (
    'KtxComparator.thenDescending',
    'comparator(b, a)',
    'comparator(a, b)',
    'tie break',
  ),
  ('KtxIterableCount.count', 'count++', 'count--', 'append one arbitrary item'),
  ('KtxIterableAggregate.findLast', 'index >= 0', 'index > 0', 'reverse guard'),
  ('KtxIterableAggregate.maxBy', 'isGreater', 'isLess', 'preferred direction'),
  ('KtxNumIterable.average', 'count++', 'count--', 'denominator'),
  ('KtxNumIterable.sum', 'sum +=', 'sum -=', 'no-overflow induction'),
  (
    'KtxIterableTransform.mapNotNull',
    '?transform(element)',
    'if (false) ?transform(element)',
    'output size',
  ),
  (
    'KtxIterableIndexed.mapIndexed',
    'transform(index, element)',
    'transform(0, element)',
    'output item',
  ),
  (
    'KtxIterableIndexed.mapIndexedTo',
    'transform(index, element)',
    'transform(element, index)',
    'output item',
  ),
  (
    'KtxMap.mapValues',
    'transform(key, value)',
    'transform(value, key)',
    'lookup',
  ),
  ('KtxMap.toList', '(key, value)', '(value, key)', 'output item'),
  (
    'KtxIterableTransform.filterNot',
    '!predicate(element)',
    'predicate(element)',
    'output size',
  ),
  (
    'KtxIterableTransform.partition',
    '? matching : rest',
    '? rest : rest',
    'matches size',
  ),
  (
    'KtxIterableTransform.zipWithNext',
    '(current, next)',
    '(next, current)',
    'output item',
  ),
  (
    'KtxIterableTransform.distinctBy',
    'if (seen.add',
    'if (!seen.add',
    'output size',
  ),
  ('_reduceIndexed', 'index = 1', 'index = 0', 'first callback index'),
  (
    'KtxMap.filterKeys',
    'if (predicate(key))',
    'if (!predicate(key))',
    'membership',
  ),
  ('KtxMap.getValue', '!containsKey(key)', 'containsKey(key)', 'absence'),
  (
    'KtxMapAggregate.any',
    'entries.any',
    'entries.every',
    'append one arbitrary item',
  ),
  ('KtxMap.onEachIndexed', 'index++', '++index', 'callbacks item'),
  (
    'Grouping.aggregate',
    '!result.containsKey',
    'result.containsKey',
    'first flag',
  ),
  ('Grouping.eachCount', 'count + 1', 'count + 2', 'append one arbitrary item'),
  ('KtxList.removeFirstOrNull', 'removeAt(0)', 'removeLast()', 'popped item'),
  (
    'KtxListSearch._binarySearch',
    'middle + 1',
    'middle + 0',
    'strict shrink right',
  ),
  (
    'KtxIterableRandom.random',
    'nextInt(source.length)',
    'nextInt(source.length-1)',
    'all and only legal choices',
  ),
  ('windowsOf', 'min(size, left)', 'max(size, left)', 'clamped end'),
  (
    'stableSort',
    'source[right]) <= 0',
    'source[right]) < 0',
    'else minimum head and stable tie',
  ),
  (
    'stableSortBy',
    'elements[order[index]]',
    'elements[index]',
    'scatter from original copy',
  ),
  (
    'KtxString.removeSurrounding',
    'prefix.length <= end',
    'prefix.length < end',
    'nonoverlap',
  ),
  (
    'KtxString.substringBeforeLast',
    'lastIndexOf',
    'indexOf',
    'selected occurrence',
  ),
  (
    'KtxString.commonSuffixWith',
    'start > first',
    'start >= first',
    'aligned ranges',
  ),
  ('KtxString._splitsPair', '0xD800', '0xDC00', 'surrogate ranges'),
  ('KtxString.trimMargin', ': line;', ': text;', 'range'),
  (
    'KtxString.chunked',
    'partialWindows: true',
    'partialWindows: false',
    'last block',
  ),
  ('KtxNullableString.isNullOrBlank', '?? true', '?? false', 'lift'),
];

Surface altered(Directory root, Surface source) {
  final edits = <String, String>{};
  // Disjoint edits in reverse offset order leave every earlier offset valid.
  final plan = challenges.toList()
    ..sort(
      (a, b) => source.members[b.$1]!.node.offset.compareTo(
        source.members[a.$1]!.node.offset,
      ),
    );
  for (final (id, old, change, _) in plan) {
    final m = source.members[id]!;
    final input =
        edits[m.path] ?? File(path.join(root.path, m.path)).readAsStringSync();
    final body = input.substring(m.node.offset, m.node.end);
    if (old.allMatches(body).length != 1) {
      throw StateError('Review the $id mutant: $old');
    }
    edits[m.path] = input.replaceRange(
      m.node.offset,
      m.node.end,
      body.replaceFirst(old, change),
    );
  }
  return Surface(root, edits: edits);
}
