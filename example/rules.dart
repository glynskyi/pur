/// Prevent negative inventory and make unsuccessful reservations atomic.
///
/// @requires available >= 0 && requested >= 0
/// @ensures result >= 0 && result <= available
/// @ensures requested <= available || result == available
/// @ensures requested > available || result + requested == available
int stockAfterReservation(int available, int requested) {
  if (requested > available) return available;
  final remaining = available - requested;
  return remaining;
}

/// Keep page requests within server limits.
///
/// @ensures result >= 1 && result <= 100
/// @ensures wanted < 1 || wanted > 100 || result == wanted
int pageSize(int wanted) => wanted < 1 ? 1 : (wanted > 100 ? 100 : wanted);

/// Count the windows containing this event. Use actual timestamps for the
/// three boundaries so the two days can have different lengths.
///
/// @requires start < split && split < end
/// @requires start <= time && time < end
/// @ensures result == 1
int matchingWindows(int time, int start, int split, int end) {
  final first = start <= time && time < split ? 1 : 0;
  final second = split <= time && time < end ? 1 : 0;
  return first + second;
}

/// The free tier cannot accidentally gain team access via a seat count.
///
/// @requires seats >= 0
/// @ensures !result || paid
/// @ensures !paid || seats == 0 || result
bool canInvite({required bool paid, required int seats}) => paid && seats > 0;

/// Exponential backoff with a cap. Multiplication only runs below the cap.
///
/// @requires seconds >= 1
/// @ensures result >= 2 && result <= 60
/// @ensures seconds >= 30 || result == 2 * seconds
int nextDelay(int seconds) {
  if (seconds >= 30) return 60;
  return seconds * 2;
}

enum Shipping() {
  express,
  standard,
  economy,
}

extension DeliveryEstimate on Shipping {
  /// Keep the published delivery window in sync with checkout.
  ///
  /// @ensures result >= 1 && result <= 7
  /// @ensures this != .express || result == 1
  int get days => switch (this) {
    .express => 1,
    .standard => 3,
    .economy => 7,
  };
}
