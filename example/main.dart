// Run with dart run example/main.dart.
// Check all examples with dart run pur --require-contracts example.

/// A coupon can reduce an invoice to zero. It cannot create credit.
///
/// @requires subtotal >= 0 && coupon >= 0
/// @ensures result >= 0 && result <= subtotal
/// @ensures coupon >= subtotal || result == subtotal - coupon
/// @ensures coupon < subtotal || result == 0
int amountDue(int subtotal, int coupon) {
  if (coupon >= subtotal) return 0;
  return subtotal - coupon;
}

void main() {
  print(amountDue(4500, 500)); // 4000
  print(amountDue(900, 1000)); // 0
  // Try changing the first return to "return subtotal - coupon" and
  // rerun the checker. Look for subtotal=0, coupon=1, result=-1.
}
