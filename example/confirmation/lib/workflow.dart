import 'submit.dart';

sealed class const Outcome();

final class const Saved(final int id) extends Outcome;

final class const Failed(final Object error) extends Outcome;

final class SaveBloc(final Submit _submit) {
  /// @sequence try await _submit.run(id) -> emit(Saved(id))
  /// @success Saved from _api.send via CheckedResponse.checked
  /// when reply.error == null && reply.data != null && reply.data.accepted
  /// @on _api.send -> emit(Failed(error))
  Future<void> save(int id, void Function(Outcome) emit) async {
    try {
      await _submit.run(id);
      emit(Saved(id));
    } catch (e) {
      emit(Failed(e));
    }
  }
}

final class SaveAsResult(final Submit _submit) {
  /// @sequence try await _submit.run(id) -> return Saved(id)
  /// @success Saved from _api.send via CheckedResponse.checked
  /// when reply.error == null && reply.data != null && reply.data.accepted
  /// @on _api.send -> return Failed(error)
  Future<Outcome> run(int id) async {
    try {
      await _submit.run(id);
      return Saved(id);
    } catch (e) {
      return Failed(e);
    }
  }
}
