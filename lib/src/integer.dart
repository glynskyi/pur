import 'package:smtlib/smtlib.dart';

import 'linear.dart';

/// The common mathematical integer representation. Keep affine expressions
/// normalized for the in-process solver. Build an expression tree only when
/// two variable quantities are multiplied.
final class Integer {
  Integer._(this.affine) : _op = '', _left = null, _right = null;
  Integer.number(BigInt value) : this._(Linear.number(value));
  Integer.variable(String name) : this._(Linear.variable(name));
  Integer._binary(this._op, this._left, this._right) : affine = null;

  static final one = Integer.number(BigInt.one);
  final Linear? affine;
  final String _op;
  final Integer? _left;
  final Integer? _right;

  bool get isConstant => affine?.terms.isEmpty ?? false;
  BigInt get constant {
    if (!isConstant) throw const Inconclusive('Expected a constant integer.');
    return affine!.constant;
  }

  Integer operator -() => Integer.number(-BigInt.one) * this;
  Integer operator -(Integer other) => this + -other;
  Integer operator +(Integer other) {
    final a = affine, b = other.affine;
    if (a != null && b != null) return Integer._(a + b);
    return Integer._binary('+', this, other);
  }

  Integer operator *(Integer other) {
    if (isConstant && other.affine != null) {
      return Integer._(other.affine!.scaled(constant));
    }
    if (other.isConstant && affine != null) {
      return Integer._(affine!.scaled(other.constant));
    }
    return Integer._binary('*', this, other);
  }

  /// Terms are immutable and may be reused by several branches.
  late final SmtInt smt = _encode();
  SmtInt _encode() {
    final row = affine;
    if (row != null) {
      var term = SmtInt.number(row.constant);
      for (final entry in row.terms.entries) {
        final x = SmtInt.variable(entry.key);
        term = term + SmtInt.number(entry.value) * x;
      }
      return term;
    }
    final a = _left!.smt, b = _right!.smt;
    return _op == '+' ? a + b : a * b;
  }

  BigInt evaluate(Map<String, BigInt> model) {
    final values = <Integer, BigInt>{};
    BigInt eval(Integer t) => values.putIfAbsent(t, () {
      if (t.affine case final row?) return row.evaluate(model);
      final a = eval(t._left!), b = eval(t._right!);
      return t._op == '+' ? a + b : a * b;
    });
    return eval(this);
  }
}
