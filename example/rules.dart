/// Prevent negative inventory and make unsuccessful reservations atomic.
///
/// @contract requires available >= 0 && requested >= 0
/// @contract ensures result >= 0 && result <= available
/// @contract ensures requested <= available || result == available
/// @contract ensures requested > available || result + requested == available
int stockAfterReservation(int available, int requested) {
  if (requested > available) return available;
  final remaining = available - requested;
  return remaining;
}

/// Keep page requests within server limits.
///
/// @contract ensures result >= 1 && result <= 100
/// @contract ensures wanted < 1 || wanted > 100 || result == wanted
int pageSize(int wanted) => wanted < 1 ? 1 : (wanted > 100 ? 100 : wanted);

/// The free tier cannot accidentally gain team access via a seat count.
///
/// @contract requires seats >= 0
/// @contract ensures !result || paid
/// @contract ensures !paid || seats == 0 || result
bool canInvite({required bool paid, required int seats}) => paid && seats > 0;

/// Exponential backoff with a cap. Multiplication only runs below the cap.
///
/// @contract requires seconds >= 1
/// @contract ensures result >= 2 && result <= 60
/// @contract ensures seconds >= 30 || result == 2 * seconds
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
  /// @contract ensures result >= 1 && result <= 7
  /// @contract ensures this != .express || result == 1
  int get days => switch (this) {
    .express => 1,
    .standard => 3,
    .economy => 7,
  };
}
