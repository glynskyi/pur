abstract interface class Catalog {
  /// @sequence from LiveCatalog in 'live_catalog.dart'
  Future<List<int>> products(int store);
}
