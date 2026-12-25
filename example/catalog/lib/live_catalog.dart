import 'catalog.dart';

abstract interface class Api {
  Future<List<int>> fetch(int store);
}

final class LiveCatalog(final Api _api) implements Catalog {
  /// @sequence reply = await _api.fetch(id) -> return reply
  @override
  Future<List<int>> products(int id) async {
    final items = await _api.fetch(id);
    return items;
  }
}
