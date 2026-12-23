import 'dart:async';

sealed class Result<T>();
final class Success<T>(final T value) extends Result<T>;
final class Failure<T>(final String reason) extends Result<T>;
final class CatalogUnavailable(final TimeoutException cause)
    implements Exception;

abstract interface class CatalogApi {
  Future<List<String>> fetch();
}

/// Three alternative policies for the same boundary.
final class Catalog(final CatalogApi api) {
  /// The caller can use an exhaustive switch to show a retry button.
  ///
  /// @contract on TimeoutException from api.fetch -> return Failure
  Future<Result<List<String>>> asResult() async {
    try {
      final products = await api.fetch();
      return Success(products);
    } on TimeoutException {
      return Failure('Try again');
    }
  }

  /// Keep transport details out of the caller's catch clause.
  ///
  /// @contract on TimeoutException from api.fetch -> throw CatalogUnavailable
  Future<List<String>> translate() async {
    try {
      return await api.fetch();
    } on TimeoutException catch (error) {
      throw CatalogUnavailable(error);
    }
  }

  /// Preserve the original exception and stack for a retry policy.
  ///
  /// @contract on TimeoutException from api.fetch -> rethrow
  Future<List<String>> propagate(void Function() recordTimeout) async {
    try {
      return await api.fetch();
    } on TimeoutException {
      recordTimeout();
      rethrow;
    }
  }
}

String label(Result<List<String>> result) => switch (result) {
  Success(:final value) => '${value.length} products',
  Failure(:final reason) => reason,
};
