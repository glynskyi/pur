# KTX 2.2.0 contract inventory

Published source. See [model, assumptions and counterexamples](README.md) before relying on these claims.

Numbers count model obligations per solver. R means reduction to primitives or a checked callee. The translation from Dart to the model is trusted in both cases.

AST marks the 22 implementations translated by the shared collection translator. Other rows use dedicated rules.

## Public API

| Source | SMT | Contract in the model |
| --- | ---: | --- |
| [`Grouping.aggregate`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/grouping.dart#L37) | 6 | Fold independently at each key, first exactly once even after a null result. |
| [`Grouping.eachCount`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/grouping.dart#L87) | 1 | For every present key store its occurrence count. |
| [`Grouping.fold`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/grouping.dart#L59) | 5 | Per-key left fold from initialValue. |
| [`Grouping.keyOf`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/grouping.dart#L21) | 1 | Preserve the constructor argument across reads. |
| [`Grouping.new`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/grouping.dart#L13) | R | Capture both arguments in order without consuming the iterable. |
| [`Grouping.reduce`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/grouping.dart#L73) | 5 | Per-key left reduction seeded by the first value. |
| [`KtxComparableIterable.isSorted`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_sort.dart#L154) | 1 | No adjacent inversion under the selected ascending order. |
| [`KtxComparableIterable.isSortedDescending`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_sort.dart#L165) | 1 | No adjacent inversion under the selected descending order. |
| [`KtxComparableIterable.max`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_sort.dart#L174) | 1 | First maximum element, StateError on empty. |
| [`KtxComparableIterable.maxOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_sort.dart#L185) | 1 | First maximum element, null on empty. |
| [`KtxComparableIterable.min`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_sort.dart#L199) | 1 | First minimum element, StateError on empty. |
| [`KtxComparableIterable.minOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_sort.dart#L210) | 1 | First minimum element, null on empty. |
| [`KtxComparableIterable.sorted`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_sort.dart#L134) | R | Stable custom or natural order on a copy. |
| [`KtxComparableIterable.sortedDescending`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_sort.dart#L143) | R | Stable reverse order on a copy. |
| [`KtxComparableList.sortDescending`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L292) | R | Stable reverse order in place. |
| [`KtxComparator.reversed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/comparisons.dart#L228) | R | Exchange arguments of the underlying comparison. |
| [`KtxComparator.thenBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/comparisons.dart#L168) | 1 | On ties use forward key comparison. |
| [`KtxComparator.thenByDescending`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/comparisons.dart#L185) | 1 | On ties use reverse key comparison. |
| [`KtxComparator.thenComparator`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/comparisons.dart#L202) | 1 | On ties use forward element comparison. |
| [`KtxComparator.thenDescending`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/comparisons.dart#L216) | 1 | On ties use reverse element comparison. |
| [`KtxIterableAggregate.allDistinct`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L385) | 1 | No key occurs twice. |
| [`KtxIterableAggregate.allDistinctBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L401) | 4 | allDistinct on exactly the projected keys. |
| [`KtxIterableAggregate.allEqual`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L413) | 1 | Empty or every value equals the first. |
| [`KtxIterableAggregate.allEqualBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L431) | 4 | allEqual on exactly the projected keys. |
| [`KtxIterableAggregate.containsAll`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L150) | 1 | Every requested key belongs to the lookup set. |
| [`KtxIterableAggregate.find`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L57) | 2 | First matching element or null. |
| [`KtxIterableAggregate.findLast`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L70) | 6 | Last matching element or null. |
| [`KtxIterableAggregate.firstNotNullOf`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L93) | 1 | Return that first non-null result or throw StateError. |
| [`KtxIterableAggregate.firstNotNullOfOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L103) | 1 | First non-null transform result, otherwise null. |
| [`KtxIterableAggregate.indexOfFirst`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L116) | 2 | First matching index or -1. |
| [`KtxIterableAggregate.indexOfLast`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L129) | 6 | Last matching index or -1. |
| [`KtxIterableAggregate.maxBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L165) | 1 | First maximum element, StateError on empty. |
| [`KtxIterableAggregate.maxByOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L179) | 1 | First maximum element, null on empty. |
| [`KtxIterableAggregate.maxOf`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L219) | 1 | First maximum projected key, StateError on empty. |
| [`KtxIterableAggregate.maxOfOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L233) | 1 | First maximum projected key, null on empty. |
| [`KtxIterableAggregate.maxOfWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L273) | 1 | First maximum projected key, StateError on empty. |
| [`KtxIterableAggregate.maxOfWithOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L288) | 1 | First maximum projected key, null on empty. |
| [`KtxIterableAggregate.maxWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L331) | 1 | First maximum element, StateError on empty. |
| [`KtxIterableAggregate.maxWithOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L343) | 1 | First maximum element, null on empty. |
| [`KtxIterableAggregate.minBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L193) | 1 | First minimum element, StateError on empty. |
| [`KtxIterableAggregate.minByOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L207) | 1 | First minimum element, null on empty. |
| [`KtxIterableAggregate.minOf`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L247) | 1 | First minimum projected key, StateError on empty. |
| [`KtxIterableAggregate.minOfOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L261) | 1 | First minimum projected key, null on empty. |
| [`KtxIterableAggregate.minOfWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L302) | 1 | First minimum projected key, StateError on empty. |
| [`KtxIterableAggregate.minOfWithOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L317) | 1 | First minimum projected key, null on empty. |
| [`KtxIterableAggregate.minWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L357) | 1 | First minimum element, StateError on empty. |
| [`KtxIterableAggregate.minWithOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L369) | 1 | First minimum element, null on empty. |
| [`KtxIterableAggregate.sumOf`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L43) | 4 | Dart left-add fold from typed zero. Mathematical integer sum when every partial result fits. |
| [`KtxIterableAssociate.associate`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_associate.dart#L15) | 5 | Map transformed pairs, retaining the last value for each key. |
| [`KtxIterableAssociate.associateBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_associate.dart#L29) | 5 | Keep the last element per key in first-key order. |
| [`KtxIterableAssociate.associateByTo`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_associate.dart#L43) | 5 | Keep the last element per key in first-key order. Reuse the destination. |
| [`KtxIterableAssociate.associateWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_associate.dart#L58) | 5 | **AST** Element keys with the last projected value. |
| [`KtxIterableAssociate.groupBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_associate.dart#L71) | 5 | Append each element in iteration order to its key bucket. |
| [`KtxIterableAssociate.groupByTo`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_associate.dart#L85) | 9 | Append each element in iteration order to its key bucket. Reuse the destination. |
| [`KtxIterableAssociate.groupingBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_associate.dart#L99) | R | Bind source and key selector without iteration. |
| [`KtxIterableCount.count`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L11) | 3 | Number of matches, or cardinality for an omitted predicate. |
| [`KtxIterableCount.none`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L26) | 1 | True iff the number of matches is zero. |
| [`KtxIterableIndexed.filterIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L333) | 4 | **AST** Keep the ordered subsequence where the predicate is true. |
| [`KtxIterableIndexed.flatMapIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L324) | 4 | **AST** Produce in iteration order all items of transform(index,element) results. |
| [`KtxIterableIndexed.foldIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L375) | 2 | Left fold returning the final accumulator with zero-based indices. |
| [`KtxIterableIndexed.forEachIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L343) | 4 | One ordered callback per element. |
| [`KtxIterableIndexed.mapIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L286) | 4 | **AST** Produce in iteration order transform(index,element) results. |
| [`KtxIterableIndexed.mapIndexedNotNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L314) | 4 | **AST** Produce in iteration order non-null transform(index,element) results. |
| [`KtxIterableIndexed.mapIndexedTo`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L299) | 4 | **AST** Append to the destination transform(index,element) results. |
| [`KtxIterableIndexed.onEachIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L358) | 4 | One ordered callback per element, returning the held sequence. |
| [`KtxIterableIndexed.reduceIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L392) | 1 | One pass. On empty throw StateError, otherwise reduce from index one. |
| [`KtxIterableIndexed.reduceIndexedOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L406) | 1 | One pass. On empty return null, otherwise reduce from index one. |
| [`KtxIterableIndexed.runningFoldIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L423) | 7 | Left fold emitting the seed and every prefix with zero-based indices. |
| [`KtxIterableIndexed.runningReduceIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L453) | 7 | Left reduction seeded with element zero, first callback index one. Empty returns []. |
| [`KtxIterableIndexed.scanIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L440) | R | Same prefix values and seed as runningFoldIndexed. |
| [`KtxIterableOfEntries.toMap`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L591) | 5 | Entry iteration with last value per key, by Map.fromEntries. |
| [`KtxIterableOfIterables.flatten`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L546) | 4 | **AST** Concatenation in outer and inner iteration order. |
| [`KtxIterableOfPairs.toMap`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L578) | 5 | **AST** Last value and first insertion order for each pair key. |
| [`KtxIterableOfPairs.unzip`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L560) | 8 | Both projections have the input length and preserve order. |
| [`KtxIterableRandom.random`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L483) | 1 | Choose an input occurrence, StateError on empty. No distribution claim. |
| [`KtxIterableRandom.randomOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L494) | 1 | Choose an input occurrence, null on empty. No distribution claim. |
| [`KtxIterableRandom.shuffled`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L474) | 1 | Fresh copy, same multiplicities under the SDK shuffle contract. |
| [`KtxIterableSort.isSortedBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_sort.dart#L92) | 1 | No adjacent inversion under the selected ascending order. |
| [`KtxIterableSort.isSortedByDescending`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_sort.dart#L104) | 1 | No adjacent inversion under the selected descending order. |
| [`KtxIterableSort.isSortedWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_sort.dart#L80) | 1 | No adjacent inversion under the selected ascending order. |
| [`KtxIterableSort.sortTo`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_sort.dart#L66) | 5 | Stable sort of destination followed by the source, preserving destination identity. |
| [`KtxIterableSort.sortedBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_sort.dart#L39) | 2 | Stable ascending key order on a copy. Selector skipped for a singleton. |
| [`KtxIterableSort.sortedByDescending`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_sort.dart#L57) | 2 | Stable descending key order on a copy. Selector skipped for a singleton. |
| [`KtxIterableSort.sortedWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_sort.dart#L16) | R | Stable copy under the supplied comparator. |
| [`KtxIterableTransform.chunked`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L118) | 2 | Consecutive nonempty blocks cover every input occurrence exactly once. |
| [`KtxIterableTransform.distinctBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L176) | 5 | Emit exactly the first occurrence of each selector key. |
| [`KtxIterableTransform.filterNot`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L47) | 4 | **AST** Keep the ordered subsequence where the predicate is false. |
| [`KtxIterableTransform.ifEmpty`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L271) | 2 | Call the fallback exactly when empty and otherwise keep identity. |
| [`KtxIterableTransform.mapNotNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L19) | 4 | **AST** Produce in iteration order non-null transform(element) results. |
| [`KtxIterableTransform.mapNotNullTo`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L32) | 4 | **AST** Append to the destination non-null transform(element) results. |
| [`KtxIterableTransform.onEach`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L257) | 4 | One ordered callback per element, returning the held sequence. |
| [`KtxIterableTransform.partition`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L158) | 9 | Stable disjoint partition of occurrences, with matching items first. |
| [`KtxIterableTransform.reduceOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L190) | 3 | Left reduction seeded with element zero. Empty returns null. |
| [`KtxIterableTransform.runningFold`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L213) | 7 | Left fold emitting the seed and every prefix. |
| [`KtxIterableTransform.runningReduce`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L237) | 7 | Left reduction seeded with element zero. Empty returns []. |
| [`KtxIterableTransform.scan`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L226) | R | Same prefix values and seed as runningFold. |
| [`KtxIterableTransform.windowed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L138) | R | Project each windowsOf interval onto list elements. |
| [`KtxIterableTransform.zip`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L66) | R | At each common index pair left then right. |
| [`KtxIterableTransform.zipWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L76) | 6 | Transform corresponding positions through the shorter input. |
| [`KtxIterableTransform.zipWithNext`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L95) | 6 | Emit exactly max(n-1,0) adjacent pairs. |
| [`KtxIterableWithCollection.count`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L13) | R | Delegate to KtxIterableCount.count. Number of matches, or cardinality for an omitted predicate. |
| [`KtxIterableWithCollection.filterIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L34) | R | Delegate to KtxIterableIndexed.filterIndexed. Keep the ordered subsequence where the predicate is true. |
| [`KtxIterableWithCollection.flatMapIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L30) | R | Delegate to KtxIterableIndexed.flatMapIndexed. Produce in iteration order all items of transform(index,element) results. |
| [`KtxIterableWithCollection.isSortedByDescending`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L88) | R | Delegate to KtxIterableSort.isSortedByDescending. No adjacent inversion under the selected descending order. |
| [`KtxIterableWithCollection.isSortedWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L82) | R | Delegate to KtxIterableSort.isSortedWith. No adjacent inversion under the selected ascending order. |
| [`KtxIterableWithCollection.mapIndexedNotNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L25) | R | Delegate to KtxIterableIndexed.mapIndexedNotNull. Produce in iteration order non-null transform(index,element) results. |
| [`KtxIterableWithCollection.mapIndexedTo`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L20) | R | Delegate to KtxIterableIndexed.mapIndexedTo. Append to the destination transform(index,element) results. |
| [`KtxIterableWithCollection.onEachIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L38) | R | Delegate to KtxIterableIndexed.onEachIndexed. One ordered callback per element, returning the held sequence. |
| [`KtxIterableWithCollection.random`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L64) | R | Delegate to KtxIterableRandom.random. Choose an input occurrence, StateError on empty. No distribution claim. |
| [`KtxIterableWithCollection.randomOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L67) | R | Delegate to KtxIterableRandom.randomOrNull. Choose an input occurrence, null on empty. No distribution claim. |
| [`KtxIterableWithCollection.reduceIndexedOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L44) | R | Delegate to KtxIterableIndexed.reduceIndexedOrNull. One pass. On empty return null, otherwise reduce from index one. |
| [`KtxIterableWithCollection.runningFoldIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L50) | R | Delegate to KtxIterableIndexed.runningFoldIndexed. Left fold emitting the seed and every prefix with zero-based indices. |
| [`KtxIterableWithCollection.runningReduceIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L61) | R | Delegate to KtxIterableIndexed.runningReduceIndexed. Left reduction seeded with element zero, first callback index one. Empty returns []. |
| [`KtxIterableWithCollection.scanIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L56) | R | Delegate to KtxIterableIndexed.scanIndexed. Same prefix values and seed as runningFoldIndexed. |
| [`KtxIterableWithCollection.sortedByDescending`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L79) | R | Delegate to KtxIterableSort.sortedByDescending. Stable descending key order on a copy. Selector skipped for a singleton. |
| [`KtxIterableWithCollection.sortedWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L72) | R | Delegate to KtxIterableSort.sortedWith. Stable copy under the supplied comparator. |
| [`KtxList.dropLast`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L36) | 2 | Complementary prefix of the clamped final k elements. |
| [`KtxList.dropLastWhile`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L54) | 2 | Complementary prefix of the maximal matching tail. |
| [`KtxList.ifEmpty`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L148) | 2 | Call the fallback exactly when empty and otherwise keep identity. |
| [`KtxList.lastIndex`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L12) | 1 | Largest valid index, or -1 on empty input. |
| [`KtxList.onEach`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L125) | 4 | One ordered callback per element, returning the receiver. |
| [`KtxList.onEachIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L136) | 4 | One ordered callback per element, returning the receiver. |
| [`KtxList.removeAll`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L65) | 5 | Keep non-members in order. Report change exactly when items were removed. |
| [`KtxList.removeFirstOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L95) | 2 | Pop the first item, preserving remaining order, or null. |
| [`KtxList.removeLastOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L105) | 2 | Pop the last item, preserving remaining order, or null. |
| [`KtxList.retainAll`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L80) | 5 | Keep members in order. Report change exactly when items were removed. |
| [`KtxList.sortWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L118) | R | Stable in-place ordering under the supplied comparison. |
| [`KtxList.takeLast`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L24) | 3 | Suffix of the clamped final k elements. |
| [`KtxList.takeLastWhile`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L44) | 3 | Suffix of the maximal matching tail. |
| [`KtxListSearch.binarySearch`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L231) | 1 | Search by custom or natural order on the validated half-open range. |
| [`KtxListSearch.binarySearchBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L254) | 1 | Search by projected nullable key on the validated half-open range. |
| [`KtxListSlice.slice`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L173) | 5 | Gather in index order, preserving repeated indices. The first invalid access raises RangeError. |
| [`KtxListSort.sortBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L193) | 2 | Stable ascending key order in place. Selector skipped for a singleton. |
| [`KtxListSort.sortByDescending`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L208) | 2 | Stable descending key order in place. Selector skipped for a singleton. |
| [`KtxListWithCollection.sortByDescending`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/with_collection.dart#L96) | R | Delegate to KtxListSort.sortByDescending. Stable descending key order in place. Selector skipped for a singleton. |
| [`KtxMap.filter`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L85) | 5 | **AST** Retain the ordered entries satisfying predicate(key,value). |
| [`KtxMap.filterKeys`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L107) | 5 | **AST** Retain the ordered entries satisfying predicate(key). |
| [`KtxMap.filterNot`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L96) | 5 | **AST** Retain the ordered entries satisfying !predicate(key,value). |
| [`KtxMap.filterValues`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L118) | 5 | **AST** Retain the ordered entries satisfying predicate(value). |
| [`KtxMap.flatMap`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L53) | 4 | **AST** Produce in iteration order all items of transform(key,value) results. |
| [`KtxMap.getOrElseIfMissing`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L149) | 2 | Return the stored value including null. Only absence invokes the fallback. |
| [`KtxMap.getValue`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L131) | 2 | Return the stored value including null. Only absence throws StateError. |
| [`KtxMap.ifEmpty`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L192) | 2 | Call the fallback exactly when empty and otherwise keep identity. |
| [`KtxMap.mapKeys`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L65) | 5 | **AST** Transform keys in entry order with last-write wins. |
| [`KtxMap.mapNotNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L43) | 4 | **AST** Produce in iteration order non-null transform(key,value) results. |
| [`KtxMap.mapToList`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L16) | 4 | **AST** Produce in iteration order transform(key,value) results. |
| [`KtxMap.mapToListTo`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L29) | 4 | **AST** Append to the destination transform(key,value) results. |
| [`KtxMap.mapValues`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L75) | 5 | **AST** Transform values in entry order with last-write wins. |
| [`KtxMap.onEach`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L169) | 4 | One key/value callback per entry. Return the receiver. |
| [`KtxMap.onEachIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L181) | 5 | Call once per entry with its zero-based index. Return the receiver. |
| [`KtxMap.toList`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L159) | 4 | **AST** One pair per entry in iteration order. |
| [`KtxMapAggregate.all`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L24) | 1 | Every entry passes, including vacuous truth. |
| [`KtxMapAggregate.any`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L14) | 1 | Some entry passes. |
| [`KtxMapAggregate.count`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L42) | 1 | Number of matching entries or the map size. |
| [`KtxMapAggregate.firstNotNullOf`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L53) | 1 | Apply KtxIterableAggregate.firstNotNullOf to entries in iteration order. Return that first non-null result or throw StateError. |
| [`KtxMapAggregate.firstNotNullOfOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L65) | 1 | Apply KtxIterableAggregate.firstNotNullOfOrNull to entries in iteration order. First non-null transform result, otherwise null. |
| [`KtxMapAggregate.maxBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L76) | 1 | Apply KtxIterableAggregate.maxBy to entries in iteration order. First maximum element, StateError on empty. |
| [`KtxMapAggregate.maxByOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L86) | 1 | Apply KtxIterableAggregate.maxByOrNull to entries in iteration order. First maximum element, null on empty. |
| [`KtxMapAggregate.maxOf`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L116) | 1 | Apply KtxIterableAggregate.maxOf to entries in iteration order. First maximum projected key, StateError on empty. |
| [`KtxMapAggregate.maxOfOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L127) | 1 | Apply KtxIterableAggregate.maxOfOrNull to entries in iteration order. First maximum projected key, null on empty. |
| [`KtxMapAggregate.maxOfWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L159) | 1 | Apply KtxIterableAggregate.maxOfWith to entries in iteration order. First maximum projected key, StateError on empty. |
| [`KtxMapAggregate.maxOfWithOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L171) | 1 | Apply KtxIterableAggregate.maxOfWithOrNull to entries in iteration order. First maximum projected key, null on empty. |
| [`KtxMapAggregate.maxWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L205) | 1 | Apply KtxIterableAggregate.maxWith to entries in iteration order. First maximum element, StateError on empty. |
| [`KtxMapAggregate.maxWithOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L214) | 1 | Apply KtxIterableAggregate.maxWithOrNull to entries in iteration order. First maximum element, null on empty. |
| [`KtxMapAggregate.minBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L97) | 1 | Apply KtxIterableAggregate.minBy to entries in iteration order. First minimum element, StateError on empty. |
| [`KtxMapAggregate.minByOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L107) | 1 | Apply KtxIterableAggregate.minByOrNull to entries in iteration order. First minimum element, null on empty. |
| [`KtxMapAggregate.minOf`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L136) | 1 | Apply KtxIterableAggregate.minOf to entries in iteration order. First minimum projected key, StateError on empty. |
| [`KtxMapAggregate.minOfOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L147) | 1 | Apply KtxIterableAggregate.minOfOrNull to entries in iteration order. First minimum projected key, null on empty. |
| [`KtxMapAggregate.minOfWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L183) | 1 | Apply KtxIterableAggregate.minOfWith to entries in iteration order. First minimum projected key, StateError on empty. |
| [`KtxMapAggregate.minOfWithOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L195) | 1 | Apply KtxIterableAggregate.minOfWithOrNull to entries in iteration order. First minimum projected key, null on empty. |
| [`KtxMapAggregate.minWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L225) | 1 | Apply KtxIterableAggregate.minWith to entries in iteration order. First minimum element, StateError on empty. |
| [`KtxMapAggregate.minWithOrNull`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L234) | 1 | Apply KtxIterableAggregate.minWithOrNull to entries in iteration order. First minimum element, null on empty. |
| [`KtxMapAggregate.none`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L33) | 1 | No matching key/value pairs, or an empty map for omitted predicate. |
| [`KtxNullableIterable.isNullOrEmpty`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L610) | 1 | True exactly for null or cardinality zero. |
| [`KtxNullableIterable.orEmpty`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L602) | 1 | Preserve identity when present, otherwise supply an empty Iterable. |
| [`KtxNullableList.orEmpty`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L303) | 1 | Preserve identity when present, otherwise supply an empty List. |
| [`KtxNullableMap.isNullOrEmpty`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L212) | 1 | True exactly for null or cardinality zero. |
| [`KtxNullableMap.orEmpty`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map.dart#L204) | 1 | Preserve identity when present, otherwise supply an empty Map. |
| [`KtxNullableSet.orEmpty`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L621) | 1 | Preserve identity when present, otherwise supply an empty Set. |
| [`KtxNullableString.isNullOrBlank`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L488) | 1 | Null or isBlank(). |
| [`KtxNullableString.isNullOrEmpty`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L479) | 1 | Null or isEmpty. |
| [`KtxNullableString.orEmpty`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L470) | 1 | Replace null by the empty string. |
| [`KtxNumIterable.average`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L462) | 2 | NaN on empty, otherwise a left-to-right double fold divided by count. |
| [`KtxNumIterable.sum`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L449) | 4 | Dart left-add fold from typed zero. Mathematical integer sum when every partial result fits. |
| [`KtxPair.first`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/tuples.dart#L30) | R | Projection of record component 1. |
| [`KtxPair.second`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/tuples.dart#L37) | R | Projection of record component 2. |
| [`KtxPairToList.toList`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/tuples.dart#L71) | R | List of 2 fields in record order. |
| [`KtxScope.also`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/standard.dart#L18) | R | Call once with the receiver and return the receiver. |
| [`KtxScope.let`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/standard.dart#L10) | R | Call once with the receiver and return the result. |
| [`KtxScope.takeIf`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/standard.dart#L29) | 1 | Keep the receiver iff the predicate is true. |
| [`KtxScope.takeUnless`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/standard.dart#L38) | 1 | Keep the receiver iff the predicate is false. |
| [`KtxSet.ifEmpty`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L532) | 2 | Call the fallback exactly when empty and otherwise keep identity. |
| [`KtxSet.onEach`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L508) | 4 | One ordered callback per element, returning the receiver. |
| [`KtxSet.onEachIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L520) | 4 | One ordered callback per element, returning the receiver. |
| [`KtxString.chunked`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L251) | 2 | Consecutive nonempty blocks cover every input occurrence exactly once. |
| [`KtxString.commonPrefixWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L294) | 6 | Longest shared prefix ending at a code-point boundary. |
| [`KtxString.commonSuffixWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L309) | 7 | Longest shared suffix ending at a code-point boundary. |
| [`KtxString.drop`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L218) | 2 | Drop up to n leading UTF-16 code units. |
| [`KtxString.dropLast`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L240) | 1 | Drop up to n trailing UTF-16 code units. |
| [`KtxString.ifBlank`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L370) | 1 | Use the fallback exactly when isBlank() holds. |
| [`KtxString.ifEmpty`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L378) | 1 | Use the fallback exactly when isEmpty holds. |
| [`KtxString.isBlank`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L355) | 1 | Exactly the strings whose SDK trim result is empty. |
| [`KtxString.isNotBlank`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L362) | 1 | Complement of isBlank. |
| [`KtxString.lines`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L287) | 1 | Split on CRLF, CR and LF, retaining empty fields. |
| [`KtxString.prependIndent`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L443) | 4 | Prefix nonblank lines. Pad shorter blank lines to the indent width. |
| [`KtxString.removePrefix`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L164) | 1 | Remove the matching Prefix once, otherwise keep the input. |
| [`KtxString.removeSuffix`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L174) | 1 | Remove the matching Suffix once, otherwise keep the input. |
| [`KtxString.removeSurrounding`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L188) | 2 | Remove both matching affixes exactly when they do not overlap. |
| [`KtxString.replaceAfter`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L114) | 4 | Replace text after the first delimiter, or return the fallback. |
| [`KtxString.replaceAfterLast`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L152) | 4 | Replace text after the last delimiter, or return the fallback. |
| [`KtxString.replaceBefore`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L95) | 4 | Replace text before the first delimiter, or return the fallback. |
| [`KtxString.replaceBeforeLast`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L133) | 4 | Replace text before the last delimiter, or return the fallback. |
| [`KtxString.replaceFirstChar`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L331) | 2 | Replace the first code point and retain the remaining units. Empty input makes no call. |
| [`KtxString.reversed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L346) | 2 | Reverse code points of well-formed UTF-16. No grapheme segmentation. |
| [`KtxString.substringAfter`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L40) | 3 | Extract text after the first delimiter, or return the fallback. |
| [`KtxString.substringAfterLast`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L76) | 3 | Extract text after the last delimiter, or return the fallback. |
| [`KtxString.substringBefore`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L24) | 3 | Extract text before the first delimiter, or return the fallback. |
| [`KtxString.substringBeforeLast`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L58) | 3 | Extract text before the last delimiter, or return the fallback. |
| [`KtxString.take`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L207) | 1 | Keep up to n leading UTF-16 code units. |
| [`KtxString.takeLast`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L229) | 2 | Keep up to n trailing UTF-16 code units. |
| [`KtxString.trimIndent`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L395) | 2 | Subtract the minimum nonblank indentation with clamping, then join retained lines. |
| [`KtxString.trimMargin`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L418) | 1 | Reject blank prefixes. Strip through the first non-space prefix when present. |
| [`KtxString.windowed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L270) | R | Project each windowsOf interval onto UTF-16 code units. |
| [`KtxTo.to`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/tuples.dart#L93) | R | Pair with receiver first, argument second. |
| [`KtxTriple.first`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/tuples.dart#L47) | R | Projection of record component 1. |
| [`KtxTriple.second`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/tuples.dart#L54) | R | Projection of record component 2. |
| [`KtxTriple.third`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/tuples.dart#L61) | R | Projection of record component 3. |
| [`KtxTripleToList.toList`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/tuples.dart#L81) | R | List of 3 fields in record order. |
| [`buildList`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/builders.dart#L15) | R | One builder call on an empty list, followed by an unmodifiable snapshot. |
| [`buildMap`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/builders.dart#L50) | R | One builder call on an empty map, followed by an unmodifiable snapshot. |
| [`buildSet`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/builders.dart#L32) | R | One builder call on an empty set, followed by an unmodifiable snapshot. |
| [`buildString`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L501) | 1 | Call builder once on a fresh buffer, return its string snapshot. |
| [`compareBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/comparisons.dart#L70) | R | Lift the five-selector lexicographic order. |
| [`compareByDescending`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/comparisons.dart#L100) | R | Use reverse key comparison. |
| [`compareByWith`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/comparisons.dart#L88) | R | Use forward key comparison. |
| [`compareValues`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/comparisons.dart#L10) | 2 | Nulls first, otherwise delegate to the comparison. |
| [`compareValuesBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/comparisons.dart#L34) | 4 | First non-zero comparison among the present selectors, in priority order. |
| [`naturalOrder`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/comparisons.dart#L108) | R | Preserve arguments of the underlying comparison. |
| [`nullsFirst`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/comparisons.dart#L129) | 2 | Nulls first, otherwise delegate to the comparison. |
| [`nullsLast`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/comparisons.dart#L148) | 2 | Nulls last, otherwise delegate to the comparison. |
| [`repeat`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/standard.dart#L50) | 2 | Call exactly on [0, max(0,times)) in order. |
| [`reverseOrder`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/comparisons.dart#L116) | R | Exchange arguments of the underlying comparison. |

## Internal declarations

| Source | SMT | Contract in the model |
| --- | ---: | --- |
| [`Grouping._source`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/grouping.dart#L19) | 1 | Preserve the constructor argument across reads. |
| [`KtxList._endOfPrefix`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L152) | 4 | Cut before the maximal trailing run of matches. |
| [`KtxListSearch._binarySearch`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L264) | 10 | On a sorted range return an equal index or the negated insertion position minus one. |
| [`KtxString._splitsPair`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L455) | 2 | A cut is internal to a UTF-16 pair iff preceded by a high surrogate and followed by a low one. |
| [`UseResult._`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/meta.dart#L16) | R | Zero-field constant constructor. |
| [`_compareNaturally`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/comparisons.dart#L157) | R | Preserve arguments of the underlying comparison. |
| [`_forEntry`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/map_aggregate.dart#L242) | R | Supply entry.key and entry.value to the callback, in that order. |
| [`_joinLines`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L511) | 5 | Omit only blank boundary lines, change remaining lines in order and separate with LF. |
| [`_largest`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L477) | 1 | Select only a strictly larger key. |
| [`_lineEnd`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/strings.dart#L507) | 1 | Consume CRLF as one delimiter, or a single CR or LF. |
| [`_naturalCompare`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/list.dart#L306) | R | Preserve arguments of the underlying comparison. |
| [`_reduceIndexed`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_transform.dart#L629) | 3 | Left reduction seeded with element zero, first callback index one. Input is nonempty. |
| [`_runLength`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/internal.dart#L59) | 1 | A positive, bounded power-of-two insertion run. |
| [`_smallest`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/iterable_aggregate.dart#L487) | 1 | Select only a strictly smaller key. |
| [`asHeld`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/internal.dart#L18) | 2 | Reuse lists, sets and queues. Otherwise materialize the iteration once. |
| [`asList`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/internal.dart#L13) | 1 | Preserve iteration order and reuse an existing list. |
| [`bestOf`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/internal.dart#L155) | 4 | First optimal element and its associated key under the supplied strict order. |
| [`countWithin`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/internal.dart#L26) | 2 | Reject negative counts, otherwise clamp to the length. |
| [`defaultRandom`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/internal.dart#L6) | R | One shared random source on successful initialization. |
| [`isGreater`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/internal.dart#L170) | 1 | Select only a strictly larger key. |
| [`isLess`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/internal.dart#L174) | 1 | Select only a strictly smaller key. |
| [`isOrdered`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/internal.dart#L179) | 2 | True exactly when every adjacent comparison is nonpositive. |
| [`itself`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/internal.dart#L192) | R | Identity on all values. |
| [`noElement`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/internal.dart#L10) | R | Construct StateError for the empty-input branch. |
| [`stableSort`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/internal.dart#L72) | 31 | Stable permutation in place for a total preorder. Compare before committing the copy. |
| [`stableSortBy`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/internal.dart#L130) | 5 | Stable ordering by cached keys. Selector calls are zero below length two, otherwise n. |
| [`useResult`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/meta.dart#L10) | R | The constant annotation is the canonical zero-field instance. |
| [`windowsOf`](https://github.com/glynskyi/ktx/blob/2.2.0/lib/src/collections/internal.dart#L42) | 7 | Visit starts 0, step, ... below length. Drop incomplete windows unless partial, then truncate. |
