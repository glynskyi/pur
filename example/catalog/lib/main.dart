import 'catalog.dart';
import 'inventory.dart';
import 'live_catalog.dart';
import 'load_products.dart';

final class _Api(final Future<List<int>> Function(int) read) implements Api {
  @override
  Future<List<int>> fetch(int store) => read(store);
}

void sameObject(Object actual, Object expected) {
  if (!identical(actual, expected)) {
    throw StateError('The object changed in transit.');
  }
}

Future<void> main() async {
  final problem = StateError('offline');
  final items = [1, 3];
  for (final delayed in [true, false]) {
    final Catalog repo = LiveCatalog(
      _Api((store) {
        if (store == 1) return Future.value(items);
        if (!delayed) throw problem;
        return Future.error(problem);
      }),
    );
    final useCase = LoadProducts(repo);
    final bloc = InventoryBloc(useCase);
    final query = InventoryQuery(useCase);
    final states = <Inventory>[];
    await bloc.refresh(2, states.add);
    sameObject((states.single as Failed).cause, problem);
    sameObject(((await query.run(2)) as Failed).cause, problem);
    await bloc.refresh(1, states.add);
    sameObject((states.last as Ready).items, items);
    sameObject(((await query.run(1)) as Ready).items, items);
  }

  print('Both adapters preserved the reply and the original error.');
}
