/// A pick list may contain the same SKU more than once.
class const Pick(final String sku, final int units);
class const Label(final String sku, final int quantity);

/// @ensures result.length == picks.length
/// @ensures result.sum(quantity) == picks.sum(units)
List<Label> labels(List<Pick> picks) =>
    picks.map((p) => Label(p.sku, p.units)).toList();

class const Booking(final int slot, final int seats);
class const Departure(final int slot, final int occupied);

/// Include every departure, even when there are no bookings.
///
/// @requires input.every((b) => 1 <= b.slot && b.slot <= 8)
/// @ensures result.length == 8
/// @ensures result[i].slot == i + 1
/// @ensures result.sum(occupied) == input.sum(seats)
List<Departure> departures(List<Booking> input) {
  final output = <Departure>[];
  for (var slot = 1; slot <= 8; slot++) {
    final group = input.where((b) => b.slot == slot);
    output.add(Departure(slot, group.fold<int>(0, (n, b) => n + b.seats)));
  }
  return output;
}

sealed class Sale(final DateTime time, final int cents);
final class Online(super.time, super.cents) extends Sale;
final class InStore(super.time, super.cents) extends Sale;

enum Channel { web, shop }

/// @ensures case Online() => .web
/// @ensures case InStore() => .shop
Channel channelOf(Sale sale) => switch (sale) {
  Online() => Channel.web,
  InStore() => .shop,
};

class const Revenue(final Channel channel, final int amount);
class const Hour(final int hour, final List<Revenue> channels);

/// One summary per channel. Empty groups contribute zero.
///
/// @ensures result.sum(amount) == sales.sum(cents)
/// @ensures case Online() => Revenue(channel: .web)
/// @ensures case InStore() => Revenue(channel: .shop)
List<Revenue> byChannel(List<Sale> sales) {
  return Channel.values.map((channel) {
    final group = switch (channel) {
      .web => sales.whereType<Online>(),
      .shop => sales.whereType<InStore>(),
    };
    return Revenue(channel, group.fold<int>(0, (n, sale) => n + sale.cents));
  }).toList();
}

/// Group a day's sales by hour. The caller chooses the timezone and date.
///
/// @requires sales.every((s) => s.time.hour >= 0 && s.time.hour < 24)
/// @ensures result.length == 24
/// @ensures result[i].hour == i
/// @ensures result.sum(channels.amount) == sales.sum(cents)
List<Hour> hourly(List<Sale> sales) {
  final output = <Hour>[];
  for (var hour = 0; hour < 24; hour++) {
    final batch = sales.where((sale) => sale.time.hour == hour).toList();
    final channels = byChannel(batch);
    output.add(Hour(hour, channels));
  }
  return output;
}

/// Keep valid zero-based offsets in order, then display one-based pages.
///
/// @ensures result == [for (final x in offsets) if (0 <= x && x < count) x + 1]
List<int> pageNumbers(List<int> offsets, int count) {
  final pages = <int>[];
  for (final offset in offsets) {
    final valid = offset < count && offset >= 0;
    if (valid) pages.add(1 + offset);
  }
  return pages;
}
