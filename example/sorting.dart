// Each rule refers to the input at entry. Equal priorities must keep FIFO order.
class const Ticket(final int priority, final String label);

/// @ensures sorted(queue, by: priority, descending: true, stable: true)
List<T> dispatch<T>(List<T> queue, int Function(T) priority) {
  final items = [...queue];
  for (var i = 1; i < items.length; i++) {
    final ticket = items[i];
    var hole = i;
    while (hole > 0 && priority(items[hole - 1]) < priority(ticket)) {
      items[hole] = items[hole - 1];
      hole--;
    }
    items[hole] = ticket;
  }
  return items;
}

/// @ensures sorted(times, stable: true)
void reorder(List<int> times) {
  for (var end = times.length - 1; end > 0; end--) {
    for (var j = 0; j < end; j++) {
      if (times[j] > times[j + 1]) {
        final t = times[j];
        times[j] = times[j + 1];
        times[j + 1] = t;
      }
    }
  }
}

/// @ensures sorted(items, compare, stable: true)
List<T> ranked<T>(List<T> items, Comparator<T> compare) {
  final pairs = items.indexed.toList();
  pairs.sort((a, b) {
    final order = compare(a.$2, b.$2);
    return order != 0 ? order : a.$1.compareTo(b.$1);
  });
  return [for (final pair in pairs) pair.$2];
}

void main() {
  const tickets = [Ticket(1, 'A'), Ticket(3, 'B'), Ticket(3, 'C')];
  final queue = dispatch(tickets, (t) => t.priority);
  print(queue.map((t) => t.label).join(', ')); // B, C, A
}
