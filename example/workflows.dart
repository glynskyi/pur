abstract interface class NotesApi {
  Future<String> save(String text);
  Future<void> delete(String id);
}

abstract interface class NotesCache {
  Future<void> put(String text);
  Future<void> evict(String id);
}

final class Notes(final NotesApi api, final NotesCache cache) {
  /// Cache the server's canonical text before notifying observers.
  ///
  /// @contract sequence await api.save -> await cache.put -> notify
  Future<void> save(String draft, void Function() notify) async {
    final saved = await api.save(draft);
    await cache.put(saved);
    notify();
  }

  /// Both local-only and synced notes must leave the cache.
  ///
  /// @contract sequence await cache.evict
  Future<void> remove(String id, {required bool synced}) async {
    if (synced) await api.delete(id);
    await cache.evict(id);
  }

  /// Notify the UI before waiting for the remote save.
  ///
  /// @contract sequence showDraft -> await api.save
  Future<String> optimisticSave(
    String draft,
    void Function(String) showDraft,
  ) async {
    showDraft(draft);
    return await api.save(draft);
  }
}
