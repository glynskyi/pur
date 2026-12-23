const daily = '''
class Row(final int cents, final int day);
class Bucket(final int day, final int total);

/// @requires rows.every((r) => 1 <= r.day && r.day <= 31)
/// @ensures result.sum(total) == rows.sum(cents)
/// @ensures result.length == 31
/// @ensures result[i].day == i + 1
List<Bucket> daily(List<Row> rows) {
  final answer = <Bucket>[];
  for (int d = 1; d <= 31; d++) {
    final batch = rows.where((row) => row.day == d);
    answer.add(Bucket(d, batch.fold<int>(0, (n, item) => n + item.cents)));
  }
  return answer;
}''';
