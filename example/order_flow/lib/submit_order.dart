import 'order_repo.dart';

final class SubmitOrder(final OrderRepo _orders) {
  /// @sequence pending(id) -> await _orders.save(owner, id)
  Future<void> run(int owner, int id, void Function(int) pending) async {
    pending(id);
    await _orders.save(owner, id);
  }
}
