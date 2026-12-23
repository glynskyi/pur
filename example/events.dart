import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';

final class AddItem(final int count);

/// Keep writes in dispatch order for this event type.
///
/// @contract transformer AddItem sequential
final class CartBloc(final Future<void> Function(int) persist)
    extends Bloc<AddItem, int> {
  this : super(0) {
    on<AddItem>(_add, transformer: sequential());
  }

  Future<void> _add(AddItem event, Emitter<int> emit) async {
    final total = state + event.count;
    await persist(total);
    emit(total);
  }
}

final class Search(final String query);

/// A new search replaces the previous event handler.
///
/// @contract transformer Search restartable
final class SearchBloc(final Future<List<String>> Function(String) find)
    extends Bloc<Search, List<String>> {
  this : super(const []) {
    on<Search>((event, emit) async {
      final matches = await find(event.query);
      if (!emit.isDone) emit(matches);
    }, transformer: restartable());
  }
}
