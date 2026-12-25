import 'response.dart';

abstract interface class Transport {
  Future<Response> send(int id);
}

abstract interface class Repository {
  /// @sequence from RemoteRepository in 'repository.dart'
  Future<void> save(int id);
}

final class RemoteRepository(final Transport _api) implements Repository {
  /// @sequence await _api.send(id)
  @override
  Future<void> save(int id) async {
    final response = await _api.send(id);
    final receipt = response.checked;
    if (!receipt.accepted) throw StateError('Save declined');
  }
}
