// A small stand-in for a generated API client.
class Parcel(final String orderId, final String tracking);

class Response(final Parcel? parcel) {
  T when<T>({
    required T Function(Parcel) shipped,
    required T Function() pending,
  }) {
    final value = parcel;
    return value == null ? pending() : shipped(value);
  }
}

sealed class Event();
class Shipped(final String orderId, final String tracking) extends Event;
class Pending() extends Event;

/// @ensures case shipped() => Shipped(orderId, tracking)
Event decode(Response response) => response.when(
  shipped: (p) => Shipped(p.orderId, p.tracking),
  pending: Pending.new,
);

class Update(final String orderId, final String tracking);

Update? toUpdate(Event event) => switch (event) {
  Shipped(:final orderId, :final tracking) => Update(orderId, tracking),
  Pending() => null,
};

// A pending order has no tracking number. A shipped parcel must survive
// even if someone changes the nullable mapper in a different file.
/// @ensures case Shipped() => Update(orderId, tracking)
List<Update> updates(List<Event> events) =>
    events.map(toUpdate).nonNulls.toList();

class Timeline(final List<Update> history);

/// @sequence events = batch.map(decode).toList()
/// -> recent = updates(events)
/// -> return Timeline([...recent, ...older])
Timeline timeline(List<Response> batch, List<Update> older) {
  final decoded = batch.map(decode).toList();
  final incoming = updates(decoded);
  return Timeline([...incoming, ...older]);
}
