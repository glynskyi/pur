/// An exact fraction. Pivots almost always see tiny numbers, so those stay in
/// machine integers. Anything larger falls back to BigInt.
final class Ratio implements Comparable<Ratio> {
  const Ratio._(this._n, this._d) : _top = null, _bottom = null;
  const Ratio._wide(BigInt this._top, BigInt this._bottom) : _n = 0, _d = 1;

  factory Ratio(BigInt n, BigInt d) {
    final g = n.gcd(d);
    if (d.isNegative) (n, d) = (-n, -d);
    if (g > BigInt.one) (n, d) = (n ~/ g, d ~/ g);
    return n.bitLength <= _bits && d.bitLength <= _bits
        ? Ratio._(n.toInt(), d.toInt())
        : Ratio._wide(n, d);
  }

  factory Ratio.whole(BigInt n) => Ratio(n, BigInt.one);

  // Two products and their sum stay below 2^52, so this is exact on the web.
  static const _bits = 25, _limit = 1 << _bits;
  static const zero = Ratio._(0, 1), one = Ratio._(1, 1);

  final int _n, _d;
  final BigInt? _top, _bottom;

  BigInt get numerator => _top ?? BigInt.from(_n);
  BigInt get denominator => _bottom ?? BigInt.from(_d);
  bool get isZero => _top == null && _n == 0;
  bool get isWhole => _bottom == null ? _d == 1 : _bottom == BigInt.one;
  int get sign => _top?.sign ?? _n.sign;

  static Ratio _reduce(int n, int d) {
    if (d != 1) {
      final g = n.gcd(d);
      if (g != 1) (n, d) = (n ~/ g, d ~/ g);
    }
    return n.abs() < _limit && d < _limit
        ? Ratio._(n, d)
        : Ratio(BigInt.from(n), BigInt.from(d));
  }

  Ratio operator -() =>
      _top == null ? Ratio._(-_n, _d) : Ratio._wide(-_top, _bottom!);
  Ratio operator -(Ratio other) => this + -other;

  Ratio operator +(Ratio other) => _top == null && other._top == null
      ? _reduce(_n * other._d + other._n * _d, _d * other._d)
      : Ratio(
          numerator * other.denominator + other.numerator * denominator,
          denominator * other.denominator,
        );

  Ratio operator *(Ratio other) => _top == null && other._top == null
      ? _reduce(_n * other._n, _d * other._d)
      : Ratio(numerator * other.numerator, denominator * other.denominator);

  Ratio get inverse => _top == null
      ? Ratio._(_n < 0 ? -_d : _d, _n.abs())
      : Ratio(denominator, numerator);

  /// Largest integer that doesn't exceed the value.
  BigInt get floor {
    final n = numerator, d = denominator;
    return (n - n % d) ~/ d;
  }

  bool operator <(Ratio other) => compareTo(other) < 0;
  bool operator >(Ratio other) => compareTo(other) > 0;

  @override
  int compareTo(Ratio other) => _top == null && other._top == null
      ? (_n * other._d).compareTo(other._n * _d)
      : (numerator * other.denominator).compareTo(
          other.numerator * denominator,
        );

  @override
  bool operator ==(Object other) =>
      other is Ratio &&
      _n == other._n &&
      _d == other._d &&
      _top == other._top &&
      _bottom == other._bottom;

  @override
  int get hashCode => Object.hash(_n, _d, _top, _bottom);

  @override
  String toString() => isWhole ? '$numerator' : '$numerator/$denominator';
}
