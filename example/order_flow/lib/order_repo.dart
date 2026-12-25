abstract interface class OrderRepo {
  /// @sequence from CachedOrders in 'data/cached_orders.dart'
  Future<void> save(int owner, int orderId);
}
