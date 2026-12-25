import '../order_repo.dart';

abstract interface class Api {
  Future<int> send(int account, int order);
}

abstract interface class Cache {
  Future<void> put(int account, int receipt);
}

final class CachedOrders(final Api _api, final Cache _cache)
    implements OrderRepo {
  /// @sequence reply = await _api.send(user, id)
  /// -> await _cache.put(user, reply)
  @override
  Future<void> save(int user, int id) async {
    final receipt = await _api.send(user, id);
    await _cache.put(user, receipt);
  }
}
