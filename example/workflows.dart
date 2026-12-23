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
  /// @sequence canonical = await api.save(draft)
  /// -> await cache.put(canonical) -> notify()
  Future<void> save(String draft, void Function() notify) async {
    final saved = await api.save(draft);
    await cache.put(saved);
    notify();
  }

  /// Both local-only and synced notes must leave the cache.
  ///
  /// @sequence await cache.evict
  Future<void> remove(String id, {required bool synced}) async {
    if (synced) await api.delete(id);
    await cache.evict(id);
  }

  /// Notify the UI before waiting for the remote save.
  ///
  /// @sequence showDraft(draft) -> await api.save(draft)
  Future<String> optimisticSave(
    String draft,
    void Function(String) showDraft,
  ) async {
    showDraft(draft);
    return await api.save(draft);
  }
}

/// Subscribers see a cached version immediately and a durable update later.
final class Feed(
  final Future<String> Function(String) read,
  final Future<String> Function(String) fetch,
  final Future<void> Function(String, String) write,
) {
  /// @sequence cached = await read(key) -> yield cached
  /// -> fresh = await fetch(key) -> await write(key, fresh) -> yield fresh
  Stream<String> watch(String key) async* {
    final previous = await read(key);
    yield previous;
    final next = await fetch(key);
    await write(key, next);
    yield next;
  }
}
