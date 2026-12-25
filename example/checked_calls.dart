/// Put the earliest late order first. A failed search leaves the queue alone.
///
/// @ensures permutation(deadlines)
/// @ensures !result || deadlines[0] < now
/// @ensures !result || forall(0, originalIndex(deadlines[0]), (k) => old(deadlines)[k] >= now)
/// @ensures result || forall(0, deadlines.length, (k) => originalIndex(deadlines[k]) == k && deadlines[k] >= now)
bool prioritizeLate(List<int> deadlines, int now) {
  final index = firstLate(deadlines, now);
  if (index == -1) return false;
  promote(deadlines, from: index);
  return true;
}

/// @ensures result == -1 || (0 <= result && result < xs.length && xs[result] < cutoff)
/// @ensures result != -1 || forall(0, xs.length, (k) => xs[k] >= cutoff)
/// @ensures forall(0, result, (k) => xs[k] >= cutoff)
int firstLate(List<int> xs, int cutoff) {
  // @invariant 0 <= i && i <= xs.length
  // @invariant forall(0, i, (k) => xs[k] >= cutoff)
  for (var i = 0; i < xs.length; i++) {
    if (xs[i] < cutoff) return i;
  }
  return -1;
}

/// @requires 0 <= from && from < items.length
/// @ensures permutation(items)
/// @ensures originalIndex(items[0]) == from
void promote<T>(List<T> items, {required int from}) {
  items.insert(0, items.removeAt(from));
}
