final class const Receipt(final bool accepted);
final class const Response(final Object? error, final Receipt? data);

extension CheckedResponse on Response {
  Receipt get checked {
    if (error != null) throw error!;
    return data!;
  }
}
