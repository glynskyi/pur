// Run with dart run example/cache.dart.
final class Article(final String id, final String title);

abstract interface class LibraryStore {
  List<Article>? get(String key);
  Future<bool> put(String key, List<Article> items);
  Future<void> synchronized(Future<void> Function() action);
}

final class WriteRejected() implements Exception;

/// Reading and replacing a shelf must address the same account.
///
/// @ensures sameKey(saved, replace)
final class Library(
  final LibraryStore store,
  final Future<Article> Function(String) download,
) {
  List<Article> saved(String account) =>
      store.get('saved/$account') ?? const [];

  /// Wait for both the wrapper and the write it manages.
  ///
  /// @awaits store.synchronized -> store.put
  Future<void> replace(String account, List<Article> articles) {
    return store.synchronized(() async {
      final key = 'saved/$account';
      final accepted = await store.put(key, articles);
      if (!accepted) throw WriteRejected();
    });
  }

  /// Replace an existing article or insert it on an empty shelf.
  /// This example assumes a single caller updates the shelf at a time.
  ///
  /// @sequence fresh = await download(id)
  /// -> await replace(account, (rows) => rows.contains(fresh))
  /// -> return fresh
  Future<Article> pin(String account, String id) async {
    final article = await download(id);
    final old = saved(account);
    final batch = [...old.where((a) => a.id != id), article];
    await replace(account, batch);
    return article;
  }
}

/// An in-memory implementation for the demo. Only writes are serialized.
class MemoryStore() implements LibraryStore {
  final _shelves = <String, List<Article>>{};
  Future<void> _tail = Future.value();

  @override
  List<Article>? get(String key) => _shelves[key];

  @override
  Future<bool> put(String key, List<Article> items) async {
    _shelves[key] = List.unmodifiable(items);
    return true;
  }

  @override
  Future<void> synchronized(Future<void> Function() action) {
    final result = _tail.then((_) => action());
    // Forward errors to the caller and let the next write proceed.
    _tail = result.catchError((Object _) {});
    return result;
  }
}

Future<void> main() async {
  final library = Library(MemoryStore(), (id) async => Article(id, 'The Moon'));
  final confirmed = await library.pin('reader', '42');
  final cached = library.saved('reader').single;
  if (!identical(cached, confirmed)) throw StateError('The shelf is stale.');
  print('Pinned ${cached.title} on an empty shelf.');
}
