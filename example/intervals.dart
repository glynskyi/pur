// Pass in the calendar boundaries from the caller. A local day can
// contain more or fewer than 24 hours.
class Scan(final DateTime at, final String parcelId);

/// @ensures result == scans.where((s) => start <= s.at && s.at < end)
List<Scan> inWindow(List<Scan> scans, DateTime start, DateTime end) =>
    scans.where((s) => !s.at.isBefore(start) && s.at.isBefore(end)).toList();

/// @ensures result == (start <= at && at < end)
bool containsInstant(DateTime at, DateTime start, DateTime end) =>
    at.compareTo(start) >= 0 && at.isBefore(end);

/// A scan at the shared boundary belongs to the second shift.
/// @requires start < change && change < end
/// @requires start <= at && at < end
/// @ensures result == 1
int shiftsFor(DateTime at, DateTime start, DateTime change, DateTime end) {
  final morning = containsInstant(at, start, change);
  final evening = containsInstant(at, change, end);
  return (morning ? 1 : 0) + (evening ? 1 : 0);
}
