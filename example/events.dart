import 'package:bloc/bloc.dart';
import 'package:bloc_concurrency/bloc_concurrency.dart';

final class AddItem(final int count);

/// Keep writes in dispatch order for this event type.
///
/// @transformer AddItem sequential
final class CartBloc(final Future<void> Function(int) persist)
    extends Bloc<AddItem, int> {
  this : super(0) {
    on<AddItem>(_add, transformer: sequential());
  }

  /// @awaits persist
  Future<void> _add(AddItem event, Emitter<int> emit) async {
    final total = state + event.count;
    await persist(total);
    emit(total);
  }
}

final class Search(final String query);

/// A new search replaces the previous event handler.
///
/// @transformer Search restartable
/// @ensures latest(Search)
final class SearchBloc(final Future<List<String>> Function(String) find)
    extends Bloc<Search, List<String>> {
  this : super(const []) {
    on<Search>((event, emit) async {
      final matches = await find(event.query);
      if (!emit.isDone) emit(matches);
    }, transformer: restartable());
  }
}

sealed class TrackingEvent();
final class Track(final String parcel) extends TrackingEvent;
final class Poll() extends TrackingEvent;

sealed class TrackingState();
final class Waiting() extends TrackingState;
final class Located(final String parcel, final String city)
    extends TrackingState;
final class TrackingFailed(final Exception error) extends TrackingState;

/// A selection and a background poll write to the same screen. A slow poll
/// for the old parcel must never overwrite the newly selected parcel.
///
/// @ensures latest(Track, Poll)
final class TrackingBloc(final Future<String> Function(String) locate)
    extends Bloc<TrackingEvent, TrackingState> {
  int _revision = 0;

  this : super(Waiting()) {
    on<Track>(_track);
    on<Poll>(_poll);
  }

  Future<void> _track(Track event, Emitter<TrackingState> emit) async {
    final request = ++_revision;
    emit(Waiting());
    try {
      final city = await locate(event.parcel);
      if (request != _revision) return;
      emit(Located(event.parcel, city));
    } on Exception catch (error) {
      if (request != _revision) return;
      emit(TrackingFailed(error));
    }
  }

  Future<void> _poll(Poll event, Emitter<TrackingState> emit) async {
    final previous = state;
    if (previous is! Located) return;
    // A skipped poll must leave the pending selection valid.
    final request = ++_revision;
    try {
      final city = await locate(previous.parcel);
      if (request == _revision) emit(Located(previous.parcel, city));
    } on Exception catch (error) {
      if (request == _revision) emit(TrackingFailed(error));
    }
  }
}

final class Refresh();
sealed class Balance();
final class Idle() extends Balance;
final class Loading() extends Balance;
final class Loaded(final int cents) extends Balance;
final class Failed(final Object error) extends Balance;

/// Ignore repeated refreshes while a read is in flight.
///
/// @transformer Refresh droppable
final class BalanceBloc(final Future<int> Function() read)
    extends Bloc<Refresh, Balance> {
  this : super(Idle()) {
    on<Refresh>(_refresh, transformer: droppable());
  }

  /// @awaits read
  /// @sequence try amount = await read() -> emit(Loaded(amount))
  /// @emits Loading -> Loaded
  /// @emits catch Loading -> Failed
  Future<void> _refresh(Refresh event, Emitter<Balance> emit) async {
    emit(Loading());
    try {
      final cents = await read();
      emit(Loaded(cents));
    } on Exception catch (error) {
      emit(Failed(error));
    }
  }
}
