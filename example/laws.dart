extension ParseRows on Iterable<String> {
  /// Keep successful conversions in the same order as the input.
  ///
  /// @law `result == [for (final row in this) ?parse(row)]`
  List<int> parsed(int? Function(String) parse) {
    final ids = <int>[];
    for (final line in this) {
      final id = parse(line);
      if (id != null) ids.add(id);
    }
    return ids;
  }
}

/// One value per key. A later write replaces the previous value.
///
/// @law `result == {for (final (id, name) in users) id: name}`
Map<int, String> byId(List<(int, String)> users) => {
  for (final (index, label) in users) index: label,
};
