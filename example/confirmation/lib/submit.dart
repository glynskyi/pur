import 'repository.dart';

final class Submit(final Repository _repo) {
  /// @sequence await _repo.save(id)
  Future<void> run(int id) async {
    await _repo.save(id);
  }
}
