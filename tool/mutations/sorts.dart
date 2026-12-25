import 'run.dart';

const _place = r'''
void F<T>(List<T> xs, int Function(T) key) {
  final n = xs.length;
  for (var i = 1; i < n; i++) {
    final v = xs[i];
    var j = i;
    while (j > 0 && key(xs[j - 1]) > key(v)) {
      xs[j] = xs[j - 1];
      j--;
    }
    xs[j] = v;
  }
}
''';

const _insert = r'''
List<T> F<T>(List<T> xs, Comparator<T> compare) {
  final a = [...xs];
  for (var i = 1; i < a.length; i++) {
    for (var j = i; j > 0; j--) {
      final x = a[j - 1];
      final y = a[j];
      if (compare(x, y) <= 0) break;
      a[j - 1] = y;
      a[j] = x;
    }
  }
  return a;
}
''';

const _select = r'''
void F<T>(List<T> xs, int Function(T) key) {
  for (var i = 0; i < xs.length - 1; i++) {
    var m = i;
    for (var j = i + 1; j < xs.length; j++) {
      if (key(xs[j]) < key(xs[m])) m = j;
    }
    final t = xs[i];
    xs[i] = xs[m];
    xs[m] = t;
  }
}
''';

const _exchange = r'''
void F<T>(List<T> xs, Comparator<T> compare) {
  for (var i = 0; i < xs.length - 1; i++) {
    for (var j = i + 1; j < xs.length; j++) {
      final x = xs[i];
      final y = xs[j];
      if (compare(x, y) > 0) {
        xs[i] = y;
        xs[j] = x;
      }
    }
  }
}
''';

const _bubble = r'''
void F<T>(List<T> xs, int Function(T) key) {
  final n = xs.length;
  for (var i = 0; i < n - 1; i++) {
    for (var j = 0; j < n - i - 1; j++) {
      final x = xs[j];
      final y = xs[j + 1];
      if (key(x) > key(y)) {
        xs[j] = y;
        xs[j + 1] = x;
      }
    }
  }
}
''';

const _indexed = r'''
List<T> F<T>(List<T> xs, Comparator<T> compare) {
  final p = [for (var i = 0; i < xs.length; i++) (i, xs[i])];
  p.sort((a, b) {
    final o = compare(a.$2, b.$2);
    return o != 0 ? o : a.$1.compareTo(b.$1);
  });
  return [for (final e in p) e.$2];
}
''';

/// Every rule in lib/src/sort*.dart under each combination of flags.
final sorts = [
  for (final (name, names, body, stride) in [
    ('place', {'i', 'j', 'n'}, _place, 1),
    ('insert', {'i', 'j', 'x', 'y'}, _insert, 2),
    ('select', {'i', 'j', 'm'}, _select, 1),
    ('exchange', {'i', 'j', 'x', 'y'}, _exchange, 1),
    ('bubble', {'i', 'j', 'n', 'x', 'y'}, _bubble, 3),
    ('indexed', {'a', 'b', 'o', 'i'}, _indexed, 1),
  ])
    for (final stable in [true, false])
      for (final descending in [true, false])
        Template(
          '$name stable=$stable descending=$descending',
          '/// @ensures sorted(xs, ${body.contains('key)') ? 'by: key' : 'compare'}, '
              'stable: $stable, descending: $descending)\n$body',
          names,
          stride: stride,
          oracle:
              'sortCheck(${_call(body)}, copies: ${body.startsWith('List')}, '
              'stable: $stable, descending: $descending)',
        ),
];

String _call(String body) {
  final argument = body.contains('key)') ? 'keyOf' : 'order';
  return body.startsWith('List')
      ? '(xs) => F(xs, $argument)'
      : '(xs) { F(xs, $argument); return xs; }';
}
