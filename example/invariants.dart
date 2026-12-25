/// @requires units >= 0
/// @ensures result == units
int transfer(int units) {
  var remaining = units;
  var moved = 0;
  // @invariant remaining >= 0 && moved >= 0 && moved + remaining == units
  // @decreases remaining
  while (remaining != 0) {
    remaining--;
    moved++;
  }
  return moved;
}

/// @ensures result == -1 || (0 <= result && result < samples.length && samples[result] > limit)
/// @ensures result != -1 || forall(0, samples.length, (k) => samples[k] <= limit)
/// @ensures forall(0, result, (k) => samples[k] <= limit)
int firstAbove(List<int> samples, int limit) {
  // @invariant 0 <= i && i <= samples.length
  // @invariant forall(0, i, (k) => samples[k] <= limit)
  for (var i = 0; i < samples.length; i++) {
    if (samples[i] > limit) return i;
  }
  return -1;
}

class const Stop(final int id, final String? name);

/// @ensures result == (a.length == b.length &&
///   forall(0, a.length, (k) =>
///     a[k].id == b[k].id && a[k].name == b[k].name))
bool sameStops(List<Stop> a, List<Stop> b) {
  if (a.length != b.length) return false;
  // @invariant 0 <= i && i <= a.length
  // @invariant forall(0, i, (k) => a[k].id == b[k].id)
  // @invariant forall(0, i, (k) => a[k].name == b[k].name)
  for (var i = 0; i < a.length; i++) {
    final left = a[i];
    final right = b[i];
    if (left.id != right.id || left.name != right.name) return false;
  }
  return true;
}
