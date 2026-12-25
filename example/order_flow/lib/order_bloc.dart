import 'submit_order.dart';

/// The event handler must forward the active account and the selected order.
/// A controller callback stands in for a state emitter in this plain Dart demo.
final class OrderBloc(final SubmitOrder _submit) {
  /// @sequence await _submit.run(account, order, emit)
  /// @sequence expanded emit(order)
  /// -> saved = await _api.send(account, order)
  /// -> await _cache.put(account, saved)
  Future<void> onConfirm(
    int account,
    int order,
    void Function(int) emit,
  ) async {
    await _submit.run(account, order, emit);
  }
}
