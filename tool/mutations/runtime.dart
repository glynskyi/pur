// Copied in front of the generated programs. Uses only dart:core.
// ignore_for_file: unused_element, unreachable_from_main
import 'dart:convert';

final class Item(final int key, final int id) {
  @override
  String toString() => '$key#$id';
}

var _calls = 0;
void tick() {
  if (++_calls > 6000) throw StateError('does not terminate');
}

int keyOf(Item x) => x.key;
// A comparator may return any magnitude.
int order(Item a, Item b) => (a.key - b.key) * 5;

Iterable<List<int>> lists(int length, int values) sync* {
  if (length == 0) {
    yield [];
    return;
  }
  for (final rest in lists(length - 1, values)) {
    for (var v = 0; v < values; v++) {
      yield [...rest, v];
    }
  }
}

final small = [
  for (var n = 0; n <= 5; n++) ...lists(n, 3),
  for (var n = 6; n <= 8; n++) ...lists(n, 2),
];

void report(int id, String? Function() check) {
  String? why;
  _calls = 0;
  try {
    why = check();
  } catch (e) {
    why = 'threw $e';
  }
  print(jsonEncode([id, why]));
}

String? sortCheck(
  List<Item> Function(List<Item>) run, {
  required bool copies,
  required bool stable,
  required bool descending,
}) {
  for (final keys in small) {
    final input = [for (final (i, k) in keys.indexed) Item(k, i)];
    final before = [...input];
    _calls = 0;
    final List<Item> out;
    try {
      out = run(input);
    } catch (e) {
      return '$keys threw $e';
    }
    if (copies && (identical(out, input) || !_same(input, before))) {
      return '$keys changed its input';
    }
    if (out.length != before.length ||
        !before.every((x) => out.where((y) => identical(x, y)).length == 1)) {
      return '$keys lost an occurrence: $out';
    }
    for (var i = 1; i < out.length; i++) {
      final a = out[i - 1], b = out[i];
      final step = descending ? a.key - b.key : b.key - a.key;
      if (step < 0) return '$keys is out of order: $out';
      if (stable && step == 0 && a.id > b.id) return '$keys moved a tie: $out';
    }
  }
  return null;
}

bool _same(List<Item> a, List<Item> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (!identical(a[i], b[i])) return false;
  }
  return true;
}

String? checkTransfer(int Function(int) run) {
  for (var n = 0; n <= 50; n++) {
    _calls = 0;
    final moved = run(n);
    if (moved != n) return 'moved $moved for $n';
  }
  return null;
}

String? checkFirst(int Function(List<int>, int) run) {
  for (final xs in small) {
    for (var limit = -1; limit <= 3; limit++) {
      _calls = 0;
      final expected = xs.indexWhere((x) => x > limit);
      final result = run([...xs], limit);
      if (result != expected) {
        return '$xs above $limit gave $result, expected $expected';
      }
    }
  }
  return null;
}

String? checkSame(bool Function(List<int>, List<int>) run) {
  final inputs = small.where((xs) => xs.length <= 4);
  for (final a in inputs) {
    for (final b in inputs) {
      _calls = 0;
      final expected =
          a.length == b.length &&
          a.indexed.every((entry) => entry.$2 == b[entry.$1]);
      if (run([...a], [...b]) != expected) {
        return 'wrong comparison of $a and $b';
      }
    }
  }
  return null;
}

String? checkPair(
  void Function(List<int>, int, int) run, {
  required bool move,
}) {
  for (final original in small) {
    for (var i = 0; i < original.length; i++) {
      for (var j = 0; j < original.length; j++) {
        final expected = List.generate(original.length, (k) {
          if (!move) {
            if (k == i) return original[j];
            if (k == j) return original[i];
            return original[k];
          }
          if (k == j) return original[i];
          if (i <= k && k < j) return original[k + 1];
          if (j < k && k <= i) return original[k - 1];
          return original[k];
        });
        final copy = [...original];
        _calls = 0;
        run(copy, i, j);
        if ('$copy' != '$expected') {
          return '$original from $i to $j gave $copy, expected $expected';
        }
      }
    }
  }
  return null;
}

String? checkInPlace(void Function(List<int>) run, {required bool increment}) {
  for (final xs in small) {
    final copy = [...xs];
    final expected = (increment ? xs.map((x) => x + 1) : xs.reversed).toList();
    _calls = 0;
    run(copy);
    if ('$copy' != '$expected') return '$xs gave $copy, expected $expected';
  }
  return null;
}

String? checkPartition(int Function(List<int>, int) run) {
  for (final original in small) {
    for (var limit = -1; limit <= 3; limit++) {
      _calls = 0;
      final xs = [...original];
      final cut = run(xs, limit);
      if (cut != original.where((x) => x < limit).length ||
          xs.take(cut).any((x) => x >= limit) ||
          xs.skip(cut).any((x) => x < limit) ||
          '${[...xs]..sort()}' != '${[...original]..sort()}') {
        return '$original partitioned at $limit gave $xs and cut $cut';
      }
    }
  }
  return null;
}

String? checkLate(bool Function(List<int>, int) run) {
  for (final original in small) {
    for (var now = -1; now <= 3; now++) {
      _calls = 0;
      final xs = [...original];
      final i = original.indexWhere((d) => d < now);
      final result = run(xs, now);
      if (result != (i >= 0) ||
          (i == -1 ? '$xs' != '$original' : xs.first != original[i]) ||
          '${[...xs]..sort()}' != '${[...original]..sort()}') {
        return '$original before $now produced $xs with result $result';
      }
    }
  }
  return null;
}
