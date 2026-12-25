/// @requires 0 <= i && i < xs.length
/// @requires 0 <= j && j < xs.length
/// @ensures permutation(xs)
/// @ensures xs[i] == old(xs)[j] && xs[j] == old(xs)[i]
/// @ensures forall(0, xs.length, (k) => k == i || k == j || xs[k] == old(xs)[k])
void swap(List<int> xs, int i, int j) {
  final saved = xs[i];
  xs[i] = xs[j];
  xs[j] = saved;
}

/// @ensures permutation(xs, old(xs))
/// @ensures forall(0, xs.length, (k) => xs[k] == old(xs)[xs.length - 1 - k])
void reverse(List<int> xs) {
  var lo = 0;
  var hi = xs.length;
  // @invariant 0 <= lo && lo <= hi && lo + hi == xs.length
  // @invariant forall(0, lo, (k) => xs[k] == old(xs)[xs.length - 1 - k])
  // @invariant forall(lo, hi, (k) => xs[k] == old(xs)[k])
  // @invariant forall(hi, xs.length, (k) => xs[k] == old(xs)[xs.length - 1 - k])
  while (lo + 1 < hi) {
    hi--;
    final saved = xs[lo];
    xs[lo] = xs[hi];
    xs[hi] = saved;
    lo++;
  }
}

/// @requires forall(0, xs.length, (k) => xs[k] < 9223372036854775807)
/// @ensures forall(0, xs.length, (k) => xs[k] == old(xs)[k] + 1)
void incrementAll(List<int> xs) {
  // @invariant 0 <= i && i <= xs.length
  // @invariant forall(0, i, (k) => xs[k] == old(xs)[k] + 1)
  // @invariant forall(i, xs.length, (k) => xs[k] == old(xs)[k])
  for (var i = 0; i < xs.length; i++) {
    xs[i] = xs[i] + 1;
  }
}

/// @requires 0 <= from && from < xs.length
/// @requires 0 <= to && to < xs.length
/// @ensures permutation(xs)
/// @ensures originalIndex(xs[to]) == from
/// @ensures forall(from, to, (k) => originalIndex(xs[k]) == k + 1)
/// @ensures forall(to + 1, from + 1, (k) => originalIndex(xs[k]) == k - 1)
/// @ensures forall(0, from, (k) => k >= to || originalIndex(xs[k]) == k)
/// @ensures forall(from + 1, xs.length, (k) => k <= to || originalIndex(xs[k]) == k)
void move<T>(List<T> xs, int from, int to) {
  xs.insert(to, xs.removeAt(from));
}
