/// Place readings below the limit first. Readings equal to the limit belong
/// to the second group. Order within either group is unspecified.
///
/// @ensures permutation(xs)
/// @ensures 0 <= result && result <= xs.length
/// @ensures forall(0, result, (k) => xs[k] < limit)
/// @ensures forall(result, xs.length, (k) => xs[k] >= limit)
int partition(List<int> xs, int limit) {
  var left = 0;
  var right = xs.length;
  // @invariant 0 <= left && left <= right && right <= xs.length
  // @invariant forall(0, left, (k) => xs[k] < limit)
  // @invariant forall(right, xs.length, (k) => xs[k] >= limit)
  while (left < right) {
    if (xs[left] < limit) {
      left++;
      continue;
    }
    right--;
    final value = xs[left];
    xs[left] = xs[right];
    xs[right] = value;
  }
  return left;
}
