import 'catalog.dart';

final class LoadProducts(final Catalog _catalog) {
  /// @sequence return await _catalog.products(store)
  Future<List<int>> run(int store) async {
    return await _catalog.products(store);
  }
}
