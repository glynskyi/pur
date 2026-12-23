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
  /// @on TimeoutException from api.fetch -> return Failure
  Future<Result<List<String>>> asResult() async {
    try {
      return Success(await api.fetch());
    } on TimeoutException {
      return Failure('Try again');
    }
  }

  /// Keep transport details out of the caller's catch clause.
  ///
  /// @on TimeoutException from api.fetch -> throw CatalogUnavailable
  Future<List<String>> translate() async {
    try {
      return await api.fetch();
    } on TimeoutException catch (error) {
      throw CatalogUnavailable(error);
    }
  }

  /// Preserve the original exception and stack for a retry policy.
  ///
  /// @on TimeoutException from api.fetch -> rethrow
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

sealed class CatalogView();
final class Products(final List<String> items) extends CatalogView;
final class RetryView(final String message) extends CatalogView;

/// @ensures case Success() => Products(value)
/// @ensures case Failure() => RetryView(reason)
CatalogView present(Result<List<String>> result) => switch (result) {
  Success(:final value) => Products(value),
  Failure(:final reason) => RetryView(reason),
};

/// @ensures case RetryView() => '/catalog/retry'
String? retryRoute(CatalogView view) {
  if (view is RetryView) return '/catalog/retry';
  return null;
}
