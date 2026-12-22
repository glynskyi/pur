final class const Clause(
  final int offset,
  final String kind,
  final String text,
);

final class const Problem(
  final int offset,
  final String code,
  final String message,
) implements Exception;

Never unsupported(int offset, String message) =>
    throw Problem(offset, 'unsupported', message);
