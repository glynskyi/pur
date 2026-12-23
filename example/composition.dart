/// A charge can spend at most the available credit.
///
/// @requires amount >= 0 && amount <= credit
/// @ensures result == credit - amount
int debit(int credit, {required int amount}) => credit - amount;

/// Refuse an unaffordable charge. Removing the guard breaks debit's contract.
///
/// @requires credit >= 0 && price >= 0
/// @ensures result == (price > credit ? credit : credit - price)
int purchase(int credit, int price) {
  if (price > credit) return credit;
  return debit(credit, amount: price);
}

enum Severity() {
  low,
  normal,
  critical,
}

extension Escalation on Severity {
  /// Reserve gaps for future levels. A new level must fit its neighbours.
  ///
  /// @increasing
  int get rank => switch (this) {
    .low => 1,
    .normal => 5,
    .critical => 10,
  };

  /// Keep each external code unambiguous, regardless of sort order.
  ///
  /// @unique
  int get wireCode => switch (this) {
    .low => 30,
    .normal => 10,
    .critical => 20,
  };

  /// A second alert may raise severity. It must never lower it.
  ///
  /// @ensures result == this || result == other
  /// @ensures result.rank >= rank && result.rank >= other.rank
  Severity escalate(Severity other) => rank >= other.rank ? this : other;
}
