import 'load_products.dart';

sealed class const Inventory();

final class const Ready(final List<int> items) extends Inventory;

final class const Failed(final Object cause) extends Inventory;

/// Two callers of one operation. The first is a BLoC-style handler.
/// The second returns an explicit success or failure value.
final class InventoryBloc(final LoadProducts _load) {
  /// @sequence try items = await _load.run(store) -> emit(Ready(items))
  /// @sequence expanded items = await _api.fetch(store) -> emit(Ready(items))
  /// @on _api.fetch -> emit(Failed(error))
  Future<void> refresh(int store, void Function(Inventory) emit) async {
    try {
      final products = await _load.run(store);
      emit(Ready(products));
    } catch (cause) {
      emit(Failed(cause));
    }
  }
}

/// An adapter can make the same error an explicit variant at its boundary.
final class InventoryQuery(final LoadProducts _load) {
  /// @sequence try items = await _load.run(store) -> return Ready(items)
  /// @on _api.fetch -> return Failed(error)
  Future<Inventory> run(int store) async {
    try {
      final products = await _load.run(store);
      return Ready(products);
    } catch (cause) {
      return Failed(cause);
    }
  }
}
