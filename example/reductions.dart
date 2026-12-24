/// Count overdue invoices. A due date of today contributes zero.
///
/// @ensures result == days.where((x) => x > 0).length
int countOverdue(List<int> days) {
  var count = 0;
  for (final day in days) {
    if (day > 0) count++;
  }
  return count;
}

/// Sum minutes logged in at most 31 daily records. The caller validates
/// these bounds before sending an approved timesheet.
///
/// @requires minutes.length <= 31
/// @requires minutes.every((m) => 0 <= m && m <= 1440)
/// @ensures result == minutes.sum
int loggedMinutes(List<int> minutes) =>
    minutes.fold<int>(0, (total, value) => total + value);

/// @requires samples.isNotEmpty
/// @ensures result == samples.reduce((a, b) => a > b ? a : b)
int peakDemand(List<int> samples) {
  var peak = samples.first;
  for (final sample in samples.skip(1)) {
    if (sample >= peak) peak = sample;
  }
  return peak;
}

extension InvoiceKeys<T> on Iterable<T> {
  /// Materialize keys even for a single invoice.
  ///
  /// @ensures calls(selector) == length
  List<int> computeKeys(int Function(T) selector) => [
    for (final item in this) selector(item),
  ];
}

abstract interface class Timesheets {
  Future<void> save(int minutes);
}

abstract interface class Analytics {
  void track();
}

class SubmitTimesheet(final Timesheets repository) {
  /// @ensures calls(repository.save) == 1
  /// @ensures calls(analytics.track) <= 1
  /// @awaits repository.save
  Future<void> submit(int minutes, Analytics analytics, bool consent) async {
    await repository.save(minutes);
    if (!consent) return;
    analytics.track();
  }
}
